# Issue 4376 (Track M1-3): pad the empty space around the UV islands of an exported ship, offline and on the CPU only.
# Filtering and mipmaps read texels just outside an island. Where those are black, dark seams bleed onto the hull. The old
# "adjacent faces" bake margin has the same fault (paint_stack.py bake, issue 2964 run 10), so every texel within --pad of an
# island is rewritten, not just the pure black ones.
#   - The maps and their roles come from the materials of every glb in the folder (CODE_damage.glb and CODE_wreck.glb share
#     the ship's maps), never from file names. A map keeps the union of all the UV triangles that use it.
#   - A texel belongs to an island when its centre lies in a UV triangle, as Cycles bakes it. Those texels never change.
#   - Every other texel within --pad takes the value of the nearest island texel (exact Euclidean distance), so two
#     islands meet halfway. Base, ORM and normal maps on one atlas copy from the same source texel,
#     except beside a rim that one of them never baked: that map is padded from the paint inside it.
#     Where a map repeats, its left and right (or top and bottom) edges are neighbours.
#   - A normal map is flat past the pad, or holds the padding of an earlier run with a larger --pad. Black is never
#     a normal, so not one black texel may stay outside the islands.
#   - A trim sheet, where one joined piece of the UVs is longer than the map and so repeats it, holds paint that this ship
#     does not use. Only its black gaps are filled.
#   - An emission map is never touched: its gutters must stay black. A map that another ship beside this one also names, or
#     that lies outside the ship folder (shared_inside), is never padded: this ship cannot know the other's islands.
#     --fleet --out-dir copies it, and one ship alone cannot be staged with it.
#   - Gutters that measure clean are left alone, unless --pad or --fill-all is given: then they must hold exactly that.
#   - A glb stores v from the top row down (texel row = v * H). Blender's own UVs run up, which is why bake_margin_check.py
#     uses (1 - v) * H on the blend. The flipped form on a glb would protect the wrong texels.
# A lossy base, ORM or normal map is written as PNG and the glb is relinked to it. --keep-format re-encodes a JPEG instead,
# which cannot keep island texels exact: the report counts how many changed.
# usage: python pad_gutters.py SHIP_DIR [--check-only | --out-dir DIR | --in-place] [--pad 16 | --fill-all]
#                              [--keep-format] [--json PATH]
#        python pad_gutters.py --fleet SHIPS_ROOT [--check-only | --out-dir DIR] [--jobs N] [the same options]
# With no mode flag it only checks. --out-dir writes a complete copy of the glbs and their maps, which then checks clean;
# the folder must be new or empty, so nothing in it, and nothing a link in it leads to, can be overwritten. --json must name
# a .json file outside the ship folders and the output folder.
# exit 0: clean, or written; 1: gutters need padding, or a ship in the fleet could not be read; 2: bad input or arguments.
import argparse
import base64
from concurrent.futures import ThreadPoolExecutor
import io
import json
import os
from pathlib import Path
import struct
import sys
import tempfile
import threading
from urllib.parse import quote, unquote

import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from dedup_inside_textures import atomic_output, read_json_chunk, relink_means  # noqa: E402
from glb_io import read_glb  # noqa: E402

PAD = 16
RING, BAND = 2, 16      # report texels up to 2 from an island, then up to 16 (surface_gate.py uses the same bands)
BLACK = 1               # a pure black texel, as bake_margin_check.py counts it
JPEG_BLACK = 8          # JPEG noise lifts unbaked black this far
JPEG_RING = 32          # and an edge inside one of its 8 x 8 blocks disturbs the rest of that block this far,
JPEG_NEAR = 16          # though more than one texel from the edge only this far (measured on this tool's own JPEGs: 21 at most)
SLIVER = .5             # texels: a thinner UV triangle is a sliver (bake_margin_check.py)
EPS = 1e-3              # texels: float32 UV rounding at 4096
MIP = 8                 # mip 3 averages 8 x 8 texels
WRONG = 8               # a mip 3 texel this far (of 255) from its islands' own colour is the wrong colour
UNPADDED_MAX = .1       # percent of gutter texels that may stay black next to an island that is not
BLEED_MAX = 1.          # percentage points of wrong colour area that padding may still remove from a clean map
ROWS = 1 << 21          # rasteriser rows held in memory at once
COPIES = 1 << 22        # wrapped triangle copies before the UVs are called broken
CHUNK = 1 << 17         # gutter texels searched at once
FLAT = (128, 128, 255)
CLAMP, MIRROR, REPEAT = 33071, 33648, 10497     # glTF sampler wrap modes
FAR = 1 << 15           # further than any two texels of a map are apart; its square twice over fits 32 bits
COMPONENT = {5121: np.uint8, 5123: np.uint16, 5125: np.uint32, 5126: np.float32}
INDEX = {5121: False, 5123: False, 5125: False}     # the component types glTF allows for vertex numbers, and for UVs,
UVS = {5121: True, 5123: True, 5126: False}         # and whether each is normalized
BYTES = {5120: 1, 5121: 1, 5122: 2, 5123: 2, 5125: 4, 5126: 4}
SHAPES = dict(SCALAR=(1, 1), VEC2=(1, 2), VEC3=(1, 3), VEC4=(1, 4), MAT2=(2, 2), MAT3=(3, 3), MAT4=(4, 4))     # columns, rows
UV_MAX = float(np.finfo(np.float32).max)        # a UV beyond this is infinite on every graphics card
BAD_DATA = (OSError, ValueError, KeyError, IndexError, TypeError, AttributeError, struct.error, OverflowError, RecursionError,
            SyntaxError, Image.DecompressionBombError)      # SyntaxError: Pillow on a PNG chunk with a wrong checksum

WRITING = threading.Lock()      # one ship at a time, so none relies on a shared map or a folder that another takes back


class PadError(Exception):
    """bad input, told in one line"""


# ---------- the glb: which UV triangles use which map ----------

def item(g, name, i):
    """a numbered entry of the glb; Python would read -1 as the last one and true as 1"""
    if type(i) is not int or i < 0:
        raise IndexError(f'"{name}" has no entry {i}')
    return g[name][i]


def whole(n):
    """a byte offset, a length or a count"""
    if type(n) is not int or n < 0:
        raise ValueError(f'{n!r} is not a whole number of 0 or more')
    return n


def check_buffer(path, g, blob):
    """a glb that is cut off, or whose buffer is not the size it says, is never written to"""
    _, start = read_json_chunk(path)        # this checks the lengths of the file and of every chunk
    data, kinds = path.read_bytes(), []
    while start < len(data):
        size, kind = struct.unpack_from('<I4s', data, start)
        kinds.append(kind)
        start += 8 + size
    if kinds not in ([], [b'BIN\0']):       # two would leave it open which one the views mean
        raise PadError(f'the glb holds {len(kinds)} chunks after its JSON; only one BIN chunk is read')
    for buffer in g.get('buffers', [])[:1]:
        if 'uri' not in buffer and not 0 <= len(blob) - whole(buffer['byteLength']) <= 3:      # padded to 4 bytes
            raise PadError(f'the glb says its buffer has {buffer["byteLength"]} bytes, and it has {len(blob)}')


def view_span(g, blob, i):
    """(bufferView, its first byte in the blob, its length), which must lie inside the glb's own buffer"""
    view = item(g, 'bufferViews', i)
    start, length = whole(view.get('byteOffset', 0)), whole(view['byteLength'])
    if whole(view['buffer']) != 0 or 'uri' in item(g, 'buffers', 0):
        raise PadError(f'bufferView {i} is not in the buffer that the glb holds')
    if start + length > whole(g['buffers'][0]['byteLength']):
        raise PadError(f'bufferView {i} runs past the end of its buffer')
    return view, start, length


def check_accessor(g, blob, i):
    """an accessor holds something, and all of it lies inside its bufferView, whatever it is for"""
    a = item(g, 'accessors', i)
    unit, (columns, rows), count = BYTES[whole(a['componentType'])], SHAPES[a['type']], whole(a['count'])
    if not count:
        raise PadError(f'accessor {i} is empty')
    size = unit * rows if columns == 1 else columns * -(-unit * rows // 4) * 4      # a matrix column fills whole 4 bytes
    parts = [(a, unit, size, count)] if 'bufferView' in a else []       # without one it is all zeros
    if 'sparse' in a:
        some, where = whole(table(a, 'sparse')['count']), table(a['sparse'], 'indices')
        if not 1 <= some <= count or where['componentType'] not in INDEX:
            raise PadError(f'accessor {i} has a broken sparse part')
        wide = BYTES[whole(where['componentType'])]
        parts += [(where, wide, wide, some), (table(a['sparse'], 'values'), unit, size, some)]
    for part, unit, size, count in parts:
        view, start, length = view_span(g, blob, part['bufferView'])
        offset, stride = whole(part.get('byteOffset', 0)), whole(view.get('byteStride', size))
        if stride < size or offset + stride * (count - 1) + size > length:
            raise PadError(f'accessor {i} runs past the end of its bufferView')
        if offset % unit or (start + offset) % unit:
            raise PadError(f'accessor {i} does not start on a multiple of {unit} bytes')


def accessor(g, blob, i, index=False):
    """the numbers of an accessor that check_accessor has passed: vertex numbers (index) or UVs"""
    a = item(g, 'accessors', i)
    if 'sparse' in a or 'bufferView' not in a:
        raise PadError(f'accessor {i} is sparse or compressed, which this tool does not read')
    view, start, length = view_span(g, blob, a['bufferView'])
    kind, allowed = whole(a['componentType']), INDEX if index else UVS
    if a['type'] != ('SCALAR' if index else 'VEC2') or index and 'byteStride' in view or (
            kind not in allowed or a.get('normalized', False) is not allowed[kind]):
        raise PadError(f'accessor {i} does not hold plain {"vertex numbers" if index else "UVs"}')
    dtype, n = np.dtype(COMPONENT[kind]), 1 if index else 2
    offset, count, size = whole(a.get('byteOffset', 0)), whole(a['count']), dtype.itemsize * n
    stride = whole(view.get('byteStride', size))
    unit = dtype.itemsize if index else 4       # glTF: every vertex starts on a multiple of 4 bytes, with a stride or not
    if stride % unit or 'byteStride' in view and stride > min(252, length):
        raise PadError(f'accessor {i} has a stride of {stride} bytes, which glTF does not allow')
    if offset % unit or (start + offset) % unit:
        raise PadError(f'accessor {i} does not start on a multiple of {unit} bytes')
    out = np.ndarray((count, n), dtype, blob, start + offset, (stride, dtype.itemsize))
    if a.get('normalized'):
        return out / np.iinfo(dtype).max
    return out


def corners(g, blob, prim, count):
    """vertex numbers of every triangle of a primitive (none for points and lines)"""
    mode = prim.get('mode', 4)
    index = accessor(g, blob, prim['indices'], index=True)[:, 0].astype(np.int64) if 'indices' in prim else np.arange(count)
    if index.min() < 0 or index.max() >= count:
        raise PadError('a primitive names a vertex that is not there')
    if len(index) < (1, 2, 2, 2, 3, 3, 3)[mode] or len(index) % {1: 2, 4: 3}.get(mode, 1):
        raise PadError(f'a primitive has {len(index)} corners, which is no whole number of points, lines or triangles')
    if mode < 4:
        return np.zeros((0, 3), np.int64)
    if mode == 4:
        return index.reshape(-1, 3)
    first = index[:-2] if mode == 5 else np.full(len(index) - 2, index[0])
    return np.stack([first, index[1:-1], index[2:]], axis=1)


def check_geometry(g, blob, m, prim):
    """every primitive must be sound, also one that no map is padded for: a glb with a broken part is never written to"""
    targets = prim.get('targets', [])
    check_lists(dict(targets=targets), 'targets')
    counts = {item(g, 'accessors', i)['count'] for owner in (prim['attributes'], *targets) for i in owner.values()}
    if len(counts) != 1 or not prim['attributes']:
        raise PadError(f'a primitive of mesh {m} has no attributes, or attributes of different lengths')
    corners(g, blob, prim, *counts)
    for name, i in prim['attributes'].items():
        if name.startswith('TEXCOORD_') and not np.isfinite(accessor(g, blob, i)).all():
            raise PadError(f'{name} of mesh {m} has UVs that are not finite numbers')


def placed(g, blob, m, prim, place):
    """the UVs of a primitive as a texture reads them, or None if it has no such set"""
    uv_set, offset, turn, scale, _ = place
    name = f'TEXCOORD_{uv_set}'
    if name not in prim['attributes']:
        return None
    uv = accessor(g, blob, prim['attributes'][name]).astype(np.float64)
    c, s = np.cos(turn), np.sin(turn)
    # As the extension's GLSL sample and paint_lint.py rgb_at. Its worked example turns the other way.
    with np.errstate(invalid='ignore', over='ignore'):      # judged just below
        u, v = uv[:, 0] * scale[0], uv[:, 1] * scale[1]
        uv = np.stack([c * u - s * v + offset[0], s * u + c * v + offset[1]], axis=1)
        if not (np.abs(uv) <= UV_MAX).all():        # what they cover is not known, so nothing can be said to lie outside
            raise PadError(f'KHR_texture_transform turns {name} of mesh {m} into UVs that are not finite numbers')
    return uv


def table(owner, key):
    """an optional JSON object; false or [] in its place is no way to leave it out"""
    value = owner.get(key, {})
    if not isinstance(value, dict):
        raise ValueError(f'"{key}" is not an object')
    return value


def slots(material):
    """(role, texture reference) for every map this tool knows, and (None, reference) for those of material extensions"""
    pbr = table(material, 'pbrMetallicRoughness')
    for role, owner, key in (('base', pbr, 'baseColorTexture'), ('orm', pbr, 'metallicRoughnessTexture'),
                             ('orm', material, 'occlusionTexture'), ('normal', material, 'normalTexture'),
                             ('emission', material, 'emissiveTexture')):
        if key in owner:
            yield role, table(owner, key)
    for name, more in table(material, 'extensions').items():
        yield from ((None, table(more, key)) for key in table({name: more}, name) if key.endswith('Texture'))


def placement(g, texture, ref):
    """(UV set, KHR_texture_transform, wrap modes) of a texture reference; equal bindings share one coverage"""
    move = table(table(ref, 'extensions'), 'KHR_texture_transform')
    sampler = item(g, 'samplers', texture['sampler']) if 'sampler' in texture else {}
    wrap = whole(sampler.get('wrapS', REPEAT)), whole(sampler.get('wrapT', REPEAT))
    if not {*wrap} <= {CLAMP, MIRROR, REPEAT}:
        raise PadError(f'texture {ref["index"]} has an unknown wrap mode {wrap}')
    uv_set = whole(ref.get('texCoord', 0))      # before anything is grouped by it: false equals 0, but names no UV set
    offset, turn, scale = tuple(move.get('offset', (0, 0))), move.get('rotation', 0), tuple(move.get('scale', (1, 1)))
    if len(offset) != 2 or len(scale) != 2 or not all(
            type(x) in (int, float) and np.isfinite(float(x)) for x in (*offset, turn, *scale)):
        raise PadError(f'texture {ref["index"]} has a broken KHR_texture_transform')
    return whole(move.get('texCoord', uv_set)), offset, turn, scale, wrap


def local(uri):
    return unquote(uri).replace('\\', '/')


def find_map(folder, uri):
    """the map's path, with its real name on disk"""
    name = local(uri)
    if name.startswith('/') or ':' in name:     # on Windows "/map.png" is no absolute path, but it leaves the folder
        raise PadError(f'{uri} is not a relative path')
    path = folder / name
    if path.is_file():
        path = path.resolve()
    want = path.name.casefold()
    names = [p for p in path.parent.iterdir() if p.name.casefold() == want and p.is_file()] if path.parent.is_dir() else []
    exact = [p for p in names if p.name == path.name]
    if not names:
        raise PadError(f'{uri} is named by the glb but is not there')
    return (exact or names)[0].resolve()


def check_lists(doc, *names):
    """a glb whose top level lists are not lists of objects is broken; say so before anything walks them"""
    if not isinstance(doc, dict):
        raise ValueError('no JSON chunk')
    for name in names:
        rows = doc.get(name, [])
        if not isinstance(rows, list) or not all(isinstance(row, dict) for row in rows):
            raise ValueError(f'"{name}" is not a list of objects')


def read_ship(folder):
    """({map path or embedded name: map record}, [(glb path, document, blob)], {uri: map path})"""
    glbs = sorted(p for p in folder.iterdir() if p.suffix.lower() == '.glb')
    if not glbs:
        raise PadError('no .glb in this folder')
    docs, found, links = [], {}, {}
    for n, path in enumerate(glbs):
        try:
            g, blob = read_glb(path)
            check_lists(g, 'images', 'textures', 'samplers', 'materials', 'meshes', 'accessors', 'bufferViews', 'buffers',
                        'nodes')
            check_buffer(path, g, blob)
            docs.append((path, g, blob))
            prims = {}
            for i in range(len(g.get('accessors', []))):
                check_accessor(g, blob, i)
            for image in g.get('images', []):
                if 'uri' in image and not (isinstance(image['uri'], str) and image['uri']):
                    raise ValueError('an image has a "uri" that is no text')
            for m, mesh in enumerate(g.get('meshes', [])):
                check_lists(mesh, 'primitives')
                if not mesh['primitives']:
                    raise PadError(f'mesh {m} has no primitives')
                for p, prim in enumerate(mesh['primitives']):
                    if not isinstance(prim['attributes'], dict):
                        raise ValueError(f'the attributes of mesh {m} are not an object')
                    if 'material' in prim:
                        item(g, 'materials', prim['material'])
                    if whole(prim.get('mode', 4)) > 6:
                        raise PadError(f'mesh {m} has an unknown primitive mode {prim["mode"]}')
                    check_geometry(g, blob, m, prim)
                    prims.setdefault(prim.get('material'), []).append((n, m, p))
            for k, material in enumerate(g.get('materials', [])):
                checked = set()
                for role, ref in slots(material):
                    texture = item(g, 'textures', ref['index'])
                    place = placement(g, texture, ref)
                    for _, m, p in prims.get(k, []) if place not in checked else []:      # whatever the map is, padded or not
                        placed(g, blob, m, g['meshes'][m]['primitives'][p], place)
                    checked.add(place)
                    if role is None and 'source' not in texture:
                        continue        # another image format, for a reader that knows it
                    if 'source' not in texture:
                        raise PadError(f'texture {ref["index"]} has no plain PNG or JPEG source')
                    i = texture['source']
                    uri = item(g, 'images', i).get('uri')
                    if uri and not uri.startswith('data:'):
                        path_or_name = links[uri] = find_map(folder, uri)
                    else:
                        path_or_name = f'{path.name} image {i}'
                    row = found.setdefault(path_or_name, dict(roles=set(), uses=set(), source=(n, i)))
                    row['roles'] |= {role} - {None}
                    row['uses'].update((*where, place) for where in prims.get(k, []))
            for i, image in enumerate(g.get('images', [])):     # maps for other slots: copied with the ship, never padded
                uri = image.get('uri')
                if uri and not uri.startswith('data:') and uri not in links:
                    try:
                        links[uri] = find_map(folder, uri)
                    except PadError:
                        continue        # nothing this tool pads needs it
                    found.setdefault(links[uri], dict(roles=set(), uses=set(), source=(n, i)))
        except BAD_DATA as e:
            raise PadError(f'{path.name} cannot be read: {type(e).__name__}: {e}') from e
    return found, docs, links


def ship_folders(root):
    return sorted(p for p in root.iterdir() if p.is_dir())


def map_users(folders):
    """{map file: the real ship folders whose glbs name it}; what cannot be read is left out, as it cannot load either"""
    users = {}
    for folder in folders:
        try:
            real = folder.resolve()
            places = {real, Path(os.path.abspath(folder))}      # "../" beside a linked folder can mean either
            for path in (p for p in folder.iterdir() if p.suffix.lower() == '.glb'):
                try:
                    doc = read_json_chunk(path)[0]
                    check_lists(doc, 'images')
                except BAD_DATA:
                    continue
                for image, place in ((image, place) for image in doc.get('images', []) for place in places):
                    try:
                        if image.get('uri') and not image['uri'].startswith('data:'):
                            users.setdefault(find_map(place, image['uri']), set()).add(real)
                    except (PadError, *BAD_DATA):
                        continue
        except OSError:
            continue
    return users


def uv_triangles(docs, uses):
    """{wrap modes: every UV triangle that uses a map that way}"""
    out = {}
    for n, m, p, place in sorted(uses):
        _, g, blob = docs[n]
        prim = g['meshes'][m]['primitives'][p]
        uv = placed(g, blob, m, prim, place)
        if uv is not None:
            out.setdefault(place[-1], []).append(uv[corners(g, blob, prim, len(uv))])
    return {wrap: np.concatenate(parts) for wrap, parts in out.items()}


# ---------- coverage ----------

def repeating(tri, axis):
    """whether one piece of the UVs, joined corner to corner, is longer than the map: only a trim sheet does that. Separate
    islands may well lie more than one map apart, or across its edge, on an ordinary atlas"""
    if not len(tri) or np.ptp(tri[..., axis]) <= 1 + 1e-6:
        return False
    if (np.ptp(tri[..., axis], axis=1) > 1 + 1e-6).any():
        return True
    points, corner = np.unique(tri[..., 0].ravel() + 1j * tri[..., 1].ravel(), return_inverse=True)
    corner = corner.reshape(-1, 3)
    a, b = np.concatenate([corner[:, :2], corner[:, 1:]]).T
    root = np.arange(len(points))       # the lowest point number each point is joined to
    while True:
        x, y = root[a], root[b]
        if (x == y).all():
            break
        np.minimum.at(root, np.maximum(x, y), np.minimum(x, y))
        while (root[root] != root).any():
            root = root[root]
    side = points.imag if axis else points.real
    low, high = side.copy(), side.copy()
    np.minimum.at(low, root, side)
    np.maximum.at(high, root, side)
    return bool((high - low > 1 + 1e-6).any())


def tiled(tri, axis, mirror):
    """move each triangle into the first tile, with a copy for every further tile it reaches; odd mirror tiles are flipped"""
    side = tri[..., axis]
    base = np.floor(side.min(axis=1))
    copies = np.maximum(np.ceil(side.max(axis=1) - base), 1)
    if copies.sum() > COPIES:
        raise PadError('the UVs run over far too many tiles')
    copies = copies.astype(np.int64)
    owner = np.repeat(np.arange(len(tri)), copies)
    tile = base[owner] + np.arange(len(owner)) - np.repeat(np.cumsum(copies) - copies, copies)
    tri = tri[owner]
    tri[..., axis] -= tile[:, None]
    if mirror:
        odd = tile % 2 == 1
        tri[odd, :, axis] = 1 - tri[odd, :, axis]
    return tri


def clamped(tri, axis, size):
    """the triangles, and the edge texels that everything past the edge of the map reads instead (size: width, height)"""
    other = 1 - axis
    out = [tri]
    for low in (True, False):
        depth = tri[..., axis] if low else 1 - tri[..., axis]       # below 0 is past this edge
        past = depth.min(axis=1) < 0
        d, along = depth[past], tri[past][..., other]
        if not len(d):
            continue
        # How far along the edge the part past it reaches: its corners, and where the triangle's sides cross the edge.
        near, far = np.where(d <= 0, along, np.inf), np.where(d <= 0, along, -np.inf)
        for a, b in ((0, 1), (1, 2), (2, 0)):
            cross = d[:, a] * d[:, b] < 0
            with np.errstate(divide='ignore', invalid='ignore'):
                at = along[:, a] + (along[:, b] - along[:, a]) * d[:, a] / (d[:, a] - d[:, b])
            near = np.column_stack([near, np.where(cross, at, np.inf)])
            far = np.column_stack([far, np.where(cross, at, -np.inf)])
        lo = np.floor(near.min(axis=1) * size[other] + EPS)
        hi = np.maximum(np.ceil(far.max(axis=1) * size[other] - EPS), lo + 1)
        lo, hi = lo / size[other], hi / size[other]
        inner = np.full(len(lo), 0 if low else 1 - 1 / size[axis])
        outer = inner + 1 / size[axis]
        for corners_ in (((inner, lo), (outer, lo), (outer, hi)), ((inner, lo), (outer, hi), (inner, hi))):
            strip = np.empty((len(lo), 3, 2))
            for k, (across, along_) in enumerate(corners_):
                strip[:, k, axis], strip[:, k, other] = across, along_
            out.append(strip)
    return np.concatenate(out)


def unwrap(parts, shape):
    """every UV triangle as the texels it really reads, by the wrap mode of each axis"""
    size = shape[::-1]
    out = [np.zeros((0, 3, 2))]
    for wrap, tri in parts.items():
        for axis, mode in enumerate(wrap):
            tri = clamped(tri, axis, size) if mode == CLAMP else tiled(tri, axis, mode == MIRROR)
        out.append(tri)
    return np.concatenate(out)


def raster(tri, shape):
    """texels whose centre lies in a triangle (edges included)"""
    h, w = shape
    hit = np.zeros(h * w, bool)
    x, y = tri[..., 0] * w - .5, tri[..., 1] * h - .5
    top = np.clip(np.ceil(y.min(axis=1) - EPS), 0, h).astype(np.int64)
    rows = np.maximum(np.clip(np.floor(y.max(axis=1) + EPS), -1, h - 1).astype(np.int64) - top + 1, 0)
    total = np.cumsum(rows)
    start = 0
    while start < len(rows):
        done = total[start - 1] if start else 0
        end = max(start + 1, int(np.searchsorted(total, done + ROWS, side='right')))
        t = np.repeat(np.arange(start, end), rows[start:end])
        row = np.arange(len(t)) - (total[t] - rows[t] - done) + top[t]
        lo, hi = x[t].min(axis=1) - EPS, x[t].max(axis=1) + EPS
        turn = np.sign((x[:, 1] - x[:, 0]) * (y[:, 2] - y[:, 0]) - (x[:, 2] - x[:, 0]) * (y[:, 1] - y[:, 0]))[t]
        for a, b in ((0, 1), (1, 2), (2, 0)):
            # Keep the side of the edge the triangle is on: slope * column <= limit.
            dx, dy = (x[:, b] - x[:, a])[t], (y[:, b] - y[:, a])[t]
            slope = turn * dy
            limit = turn * (dx * (row - y[t, a]) + dy * x[t, a]) + EPS * np.hypot(dx, dy)
            with np.errstate(divide='ignore', invalid='ignore'):
                cut = limit / slope
            hi = np.where(slope > 0, np.minimum(hi, cut), hi)
            lo = np.where(slope < 0, np.maximum(lo, cut), lo)
            lo[(slope == 0) & (limit < 0)] = np.inf
        with np.errstate(invalid='ignore'):
            first, last = np.maximum(np.ceil(lo), 0), np.minimum(np.floor(hi), w - 1)
        keep = first <= last
        at = row[keep] * w
        delta = np.zeros(h * w + 1, np.int32)
        np.add.at(delta, at + first[keep].astype(np.int64), 1)
        np.add.at(delta, at + last[keep].astype(np.int64) + 1, -1)
        hit |= np.cumsum(delta[:-1], dtype=np.int32) > 0
        if hit.all():
            break       # a tiled trim map: nothing left to find
        start = end
    return hit.reshape(shape)


def grow(mask, steps, loop=(False, False)):
    """the mask and its 8 neighbours, steps times; loop: (rows, columns) that carry on at the opposite edge"""
    for _ in range(steps):
        tall = mask.copy()
        tall[1:] |= mask[:-1]
        tall[:-1] |= mask[1:]
        if loop[0]:
            tall[0] |= mask[-1]
            tall[-1] |= mask[0]
        mask = tall.copy()
        mask[:, 1:] |= tall[:, :-1]
        mask[:, :-1] |= tall[:, 1:]
        if loop[1]:
            mask[:, 0] |= tall[:, -1]
            mask[:, -1] |= tall[:, 0]
    return mask


def split(parts, shape):
    """the UV triangles of every wrap mode, as (solid ones, slivers); one with no area reads no texel and is left out. Before
    clamping: that turns whatever lies past the edge of the map into a strip one texel wide"""
    solid, slivers = {}, {}
    for wrap, tri in parts.items():
        edges = (tri - np.roll(tri, 1, axis=1)) * shape[::-1]
        area = np.abs(edges[:, 0, 0] * edges[:, 1, 1] - edges[:, 0, 1] * edges[:, 1, 0])
        thick = area / np.maximum(np.hypot(edges[..., 0], edges[..., 1]).max(axis=1), 1e-9)      # texels
        solid[wrap], slivers[wrap] = tri[thick >= SLIVER], tri[(thick < SLIVER) & (thick > 1e-6)]
    return solid, slivers


def coverage(parts, shape):
    """(texels on an island, texels that only slivers cover)"""
    solid, slivers = (raster(unwrap(some, shape), shape) for some in split(parts, shape))
    slivers &= ~solid
    return solid | slivers, slivers


def colour(a):
    """the colour channels, without alpha"""
    return a[..., :3 if a.shape[2] >= 3 else 1]


def peak(a):
    """the brightest channel of every texel (channel by channel is several times faster than a.max(axis=2))"""
    out = a[..., 0]
    for c in range(1, a.shape[-1]):
        out = np.maximum(out, a[..., c])
    return out


def black(a, level):
    return peak(colour(a)) <= level


def spread(mask, island, steps, loop):
    """the mask grown step by step inside the islands, so it never jumps a gap to the island beside it"""
    for _ in range(steps):
        mask = grow(mask, 1, loop) & island
    return mask


def seeds(island, slivers, pixels, loop):
    """island texels whose value may be copied outward in this map; the ones left out are still never changed"""
    beside = grow(island & ~slivers, 1, loop)     # a sliver's texel gives way to solid paint beside it
    # Black on the rim only, with paint just inside it on the same island, was never baked, nor was a black sliver. Black
    # that carries on into the island is really black. Another map cannot tell: each is baked by itself.
    dark = island & black(pixels, JPEG_BLACK)     # one level for both formats: a JPEG is stored as PNG and checked again
    rim = island & grow(~island, 2, loop)
    unbaked = dark & rim & spread(island & ~dark, island, 3, loop) & ~grow(dark & ~rim, 2, loop)
    return island & ~(slivers & (beside | dark)) & ~unbaked


def nearest(seed, island, reach, loop):
    """(gutter texels, the nearest seed of each, the squared distance), flat texel numbers, exact up to reach"""
    h, w = seed.shape
    row = np.arange(h, dtype=np.int32)[:, None]
    up = np.maximum.accumulate(np.where(seed, row, -FAR), axis=0)
    down = np.minimum.accumulate(np.where(seed, row, 2 * FAR)[::-1], axis=0)[::-1]
    if loop[0]:     # the last seed of a column is also above its first row, and the first below its last
        last, first = up[-1], down[0]
        up = np.maximum(up, np.where(last >= 0, last - h, -FAR)).astype(np.int32)
        down = np.minimum(down, np.where(first < h, first + h, 2 * FAR)).astype(np.int32)
    odd = (row + np.arange(w, dtype=np.int32)) & 1 > 0
    above, below = row - up, down - row
    pick = np.where((above < below) | ((above == below) & odd), up, down)       # equal distances alternate, so no side wins
    drop = np.minimum(np.minimum(above, below), FAR).ravel().astype(np.int32)
    del up, down, above, below
    pick = pick.ravel() % h
    odd = odd.ravel()
    limit = min(reach ** 2, FAR ** 2 - 1)
    gutter = np.flatnonzero(~island).astype(np.int32)
    found = [(gutter[:0],) * 3]
    for start in range(0, len(gutter), CHUNK):      # rows do not depend on each other, and small pieces stay in the cache
        at = gutter[start:start + CHUNK]
        best, column = drop[at] ** 2, at % w
        source = column.copy()
        live = np.arange(len(at))
        for dx in range(1, min(reach, w // 2 if loop[1] else w - 1) + 1):
            live = live[best[live] > dx * dx]
            if not len(live):
                break
            here = at[live]
            x = column[live]
            sides = [(x - dx) % w, (x + dx) % w]
            reached = (True, True) if loop[1] else (x >= dx, x + dx < w)
            cost = [np.where(ok, drop[here - x + side] ** 2 + dx * dx, 2 * FAR ** 2 - 1) for side, ok in zip(sides, reached)]
            left = (cost[0] < cost[1]) | ((cost[0] == cost[1]) & odd[here])
            cost = np.where(left, cost[0], cost[1])
            better = cost < best[live]
            won = live[better]
            best[won] = cost[better]
            source[won] = np.where(left, *sides)[better]
        keep = best <= limit
        at, source = at[keep], source[keep]
        found.append((at, pick[at - at % w + source] * w + source, best[keep]))
    return tuple(np.concatenate(part) for part in zip(*found))


def paint_for(near, seed, island, reach, loop):
    """(gutter texels, the nearest seed of each, the squared distance to the nearest island texel): --pad counts from the
    edge of the island, though its rim may hold no paint. near: nearest(island, island, reach, loop)"""
    at, source, distance = near
    if not seed.any():
        return (at[:0],) * 3
    if np.array_equal(seed, island):
        return near
    found = np.full(seed.size, -1, np.int32)
    todo = np.zeros(seed.shape, bool)
    todo.reshape(-1)[at] = True
    for far in (reach + 8, 2 * max(seed.shape)):       # nearly all have paint just inside the rim; a black sliver may not
        here, source, _ = nearest(seed, ~todo, far, loop)
        found[here] = source
        todo.reshape(-1)[here] = False
        if not todo.any():
            break
    return at, found[at], distance


# ---------- padding and its measures ----------

def stray(pixels, fmt, far, repeats):
    """texels of a normal map past the pad that should be flat and are not; far: texels neither on an island nor padded"""
    if repeats:     # the rest of a repeating sheet is paint, not background
        return far & black(pixels, JPEG_BLACK)
    off = peak(np.abs(colour(pixels).astype(np.int16) - np.array(FLAT, np.int16)))
    if fmt != 'JPEG':
        return far & (off > 0)
    return far & (off > tolerance(np.where(far[..., None], np.array(FLAT, np.int16), colour(pixels).astype(np.int16))))


def tolerance(expected):
    """how far each texel of a JPEG may be from the expected colour: more only beside a jump in that colour itself"""
    jump = np.zeros(expected.shape[:2], bool)
    for mark, a in ((jump, expected), (jump.T, expected.swapaxes(0, 1))):
        step = peak(np.abs(a[1:] - a[:-1])) > JPEG_BLACK
        mark[1:] |= step
        mark[:-1] |= step
    beside = grow(jump, 1)
    return np.where(beside, JPEG_RING, np.where(grow(beside, 7), JPEG_NEAR, JPEG_BLACK))


def deeper(pixels, fmt, holes, far, seed, island, reach, loop):
    """the (texels, sources) of an earlier run with a larger pad, or None: island paint in every texel out to one distance
    from the islands, and flat beyond it. holes: black texels to be filled, which are no evidence of a pad"""
    lossy = fmt == 'JPEG'
    limit, loose, spare = (JPEG_BLACK, JPEG_RING, UNPADDED_MAX / 100 * far.sum()) if lossy else (0, 0, 0)
    texels = colour(pixels).reshape(-1, 3).astype(np.int16)
    flat = np.array(FLAT, np.int16)
    first = reach + 1
    for further in (first, 2 * max(seed.shape)):       # the first ring rules most maps out at once
        every, origin, away = paint_for(nearest(island, island, further, loop), seed, island, further, loop)
        value = texels[origin]
        value[peak(value) <= JPEG_BLACK] = flat
        pick = far.ravel()[every]
        at, want, distance, hole = every[pick], value[pick], away[pick], holes.ravel()[every[pick]]
        from_paint, from_flat = peak(np.abs(texels[at] - want)), peak(np.abs(texels[at] - flat))
        # Where does the pad end? At the ring before the first that holds more of anything else than paint, or a few specks
        # would pass for a wide pad. Flat where flat belongs is neither: the paint of a slanted edge may skip a ring.
        strong = peak(np.abs(want - flat)) > limit
        paint = (from_paint <= loose) & (from_paint < from_flat) & (from_flat > limit) & ~hole
        gap = ~paint & (strong | (from_flat > limit))
        ring = np.ceil(np.sqrt(distance)).astype(np.int64)
        gaps, paints, sure = (np.bincount(ring[some], minlength=further + 2) for some in (gap, paint, paint & strong))
        lost = gaps > paints
        lost[-1] = True
        sure[lost.argmax():] = 0
        # Paint too faint to tell from flat is no proof further out than the first ring without any.
        lost[first:] |= paints[first:] == 0
        paints[lost.argmax():] = 0
        edge = max(np.flatnonzero(paints + sure), default=0)
        if further == first and not gaps[first] and not paints[first]:
            continue        # that ring is flat as it should be, so it tells nothing yet
        if not edge:
            return None
    # And is all of it that paint, and all beyond it flat?
    inner = away <= edge ** 2
    expected = np.tile(flat, (seed.size, 1))
    expected[island.ravel()] = texels[island.ravel()]
    expected[every[inner]] = value[inner]
    allowed = np.zeros(seed.size, np.int64)
    if lossy:
        allowed = tolerance(expected.reshape(*seed.shape, 3)).ravel()
        # The save disturbed a rim texel on such a jump as well, after the pad had copied it: one step more for its copies.
        allowed[every[inner]] += JPEG_BLACK * (allowed[origin[inner]] == JPEG_RING)
    wrong = far & ~holes & (peak(np.abs(texels - expected)) > allowed).reshape(seed.shape)
    return None if wrong.sum() > spare else (every[inner], origin[inner])


def padded(pixels, role, level, island, at, source, repeats=False):
    """a copy with the gutter filled; an alpha channel is left as it is"""
    out = pixels.copy()
    if repeats:     # a trim sheet: whatever is not black is paint
        gap = black(pixels, level).ravel()[at]
        at, source = at[gap], source[gap]
    colour(out.reshape(-1, 1, out.shape[2]))[at, 0] = colour(pixels.reshape(-1, 1, out.shape[2]))[source, 0]
    if role == 'normal':        # beside an island whose own normals are black: no tangent normal is
        colour(out)[~island & black(out, level)] = FLAT
    return out


def blocks(a):
    """sums over 8 x 8 texels, the edge texels repeated when the size is no multiple of 8"""
    h, w = a.shape[:2]
    if h % MIP or w % MIP:
        a = np.pad(a, ((0, -h % MIP), (0, -w % MIP), (0, 0)), 'edge')
    h, w, n = -(-h // MIP), -(-w // MIP), a.shape[2]
    rows = a.reshape(h, MIP, -1).sum(axis=1, dtype=np.uint16)
    return rows.reshape(h, w, MIP, n).sum(axis=2, dtype=np.uint32).astype(np.float64)


def bleed(pixels, seed, truth):
    """mip 3 colour against the islands' own colour: percent of island area that is wrong, mean error at island edges"""
    count = blocks(seed[..., None])[..., 0]
    used = count > 0
    error = np.abs(blocks(colour(pixels)) / MIP ** 2 - truth)[used].max(axis=1)
    count = count[used]
    edge = count < MIP ** 2
    return dict(mip3_wrong_pct=100 * float(count[error > WRONG].sum() / max(1, count.sum())),
                mip3_edge_error=float((error * count)[edge].sum() / max(1, count[edge].sum())))


def measure(pixels, role, level, seed, fill, truth, pad):
    """gutter and mip measures of one map; "unpadded" is black beside an island that is not, or any black on a normal map"""
    at, source, distance = fill
    bright = peak(colour(pixels)).ravel()
    out = {}
    for name, lo, hi in (('ring_1_2', 0, RING), ('band_3_16', RING, BAND), ('gutter', 0, pad)):
        hi = min(hi, pad)
        pick = (distance > lo * lo) & (distance <= hi * hi)
        dark = bright[at[pick]] <= BLACK
        n = max(1, len(dark))
        out[f'{name}_texels'] = len(dark)
        out[f'{name}_black_pct'] = 100 * int(dark.sum()) / n
        out[f'{name}_unpadded_pct'] = 100 * int((dark & ((role == 'normal') | (bright[source[pick]] > level))).sum()) / n
    out.update(bleed(pixels, seed, truth))
    return out


def is_clean(before, after):
    return (all(before[f'{k}_unpadded_pct'] <= UNPADDED_MAX for k in ('ring_1_2', 'band_3_16', 'gutter'))
            and before['mip3_wrong_pct'] - after['mip3_wrong_pct'] <= BLEED_MAX)


def far_pct(wrong, far):
    return 100 * int(wrong.sum()) / max(1, int(far.sum()))


def picture(name, data):
    """the decoded PNG or JPEG"""
    with Image.open(io.BytesIO(data)) as im:
        if im.format not in ('PNG', 'JPEG'):
            raise PadError(f'{name} is a {im.format} image, and a glb may only use PNG and JPEG')
        im.verify()     # the checksums of a PNG, which load() does not look at; it leaves the image unusable
    im = Image.open(io.BytesIO(data))
    im.load()
    return im


def check_map(key, row, docs):
    """a map that is copied or left as it is must still be a picture: a ship with a broken one does not load"""
    name = key if isinstance(key, str) else key.name
    if not row['roles'] and not isinstance(key, str) and key.suffix.lower() not in ('.png', '.jpg', '.jpeg'):
        return      # for an extension that has its own image format
    try:
        if isinstance(key, str):
            n, i = row['source']
            _, g, blob = docs[n]
            if 'bufferView' not in g['images'][i]:
                data = base64.b64decode(g['images'][i]['uri'].partition(';base64,')[2], validate=True)
            else:
                _, start, length = view_span(g, blob, g['images'][i]['bufferView'])
                data = blob[start:start + length]
        else:
            data = key.read_bytes()
        picture(name, data)
    except BAD_DATA as e:
        raise PadError(f'{name} cannot be read: {type(e).__name__}: {e}') from e


def load_map(key, row, docs):
    """pixels (height, width, channels) and format of a map file or an image inside the glb"""
    name = key if isinstance(key, str) else key.name
    try:
        if isinstance(key, str):
            n, i = row['source']
            _, g, blob = docs[n]
            image = g['images'][i]
            if 'bufferView' not in image:
                raise PadError(f'{name} is a data uri, which this tool does not read')
            _, start, length = view_span(g, blob, image['bufferView'])
            data = blob[start:start + length]
        else:
            data = key.read_bytes()
        if data[:8] == b'\x89PNG\r\n\x1a\n' and data[24] > 8:       # PIL reads 16 bit RGB as 8 bit without a word
            raise PadError(f'{name} is a {data[24]} bit PNG; only 8 bit maps are read, so that no detail is lost')
        with picture(name, data) as im:
            if 'transparency' in im.info:
                raise PadError(f'{name} marks one colour as see-through, which would be lost')
            if im.mode not in ('L', 'LA', 'RGB', 'RGBA'):
                raise PadError(f'{name} is stored as {im.mode}; only 8 bit grey, RGB and RGBA maps are read')
            if max(im.size) > FAR // 2:
                raise PadError(f'{name} is {im.size[0]} x {im.size[1]}, too large to read')
            a = np.asarray(im)
            return a.reshape(*a.shape[:2], -1), im.format, im.info.get('icc_profile')
    except BAD_DATA as e:
        raise PadError(f'{name} cannot be read: {type(e).__name__}: {e}') from e


def encode(pixels, fmt, icc):
    out = io.BytesIO()
    options = dict(quality=95, subsampling=0) if fmt == 'JPEG' else {}
    if icc:
        options['icc_profile'] = icc
    Image.fromarray(pixels[..., 0] if pixels.shape[2] == 1 else pixels).save(out, fmt, **options)
    return out.getvalue()


def saved(pixels, fmt, icc):
    """the bytes of a map's new file, and the texels a reader gets back from them"""
    data = encode(pixels, fmt, icc)
    with Image.open(io.BytesIO(data)) as im:
        return data, np.asarray(im).reshape(pixels.shape)


def pad_atlas(group, docs, opt, write):
    """the report rows of the maps that share one set of UV triangles and one size, with the new files' bytes"""
    shape = group[0]['pixels'].shape[:2]
    parts, notes = uv_triangles(docs, group[0]['uses']), []
    if any(turn for *_, (_, _, turn, _, _) in group[0]['uses']):
        notes.append('its UVs are rotated by KHR_texture_transform, which the Godot importer ignores')
    loop = tuple(any(wrap[axis] == REPEAT for wrap in parts) for axis in (1, 0))       # rows, columns
    solid = split(parts, shape)[0]
    repeats = any(wrap[axis] != CLAMP and repeating(tri, axis) for wrap, tri in solid.items() for axis in (0, 1))
    if repeats:
        notes.append('a trim sheet that repeats: only its black gaps are filled')
    island, slivers = coverage(parts, shape)
    if not island.any():
        return [dict(map=m['name'], role=m['role'], skipped='no UV triangle uses it') for m in group], {}
    if island.all():
        return [dict(map=m['name'], role=m['role'], skipped='the UVs fill the whole map: it has no gutter') for m in group], {}
    reach = max(shape) * 2 if opt.fill_all else opt.pad
    near = nearest(island, island, reach, loop)
    for n, m in enumerate(group):
        m['seed'] = seed = seeds(island, slivers, m['pixels'], loop)
        same = next((o for o in group[:n] if np.array_equal(o['seed'], seed)), None)
        if same:
            m.update((k, same[k]) for k in ('seed', 'fill', 'far', 'count'))
            continue
        m['fill'] = fill = paint_for(near, seed, island, reach, loop)
        m['far'] = ~island
        m['far'].reshape(-1)[fill[0]] = False
        m['count'] = np.maximum(blocks(seed[..., None]), 1)
    rows, files = [], {}

    def background(m, pixels, fmt, holes):
        """(percent of a normal map past the pad that is not flat, the larger pad that explains it or None)"""
        seed, far = m['seed'], m['far']
        pct = far_pct(stray(pixels, fmt, far, repeats), far)
        if pct <= (UNPADDED_MAX if fmt == 'JPEG' else 0) or repeats or not seed.any():
            return pct, None
        return pct, deeper(pixels, fmt, holes, far, seed, island, reach, loop)

    for m in group:
        spare = UNPADDED_MAX if m['format'] == 'JPEG' else 0
        seed, fill, far = m['seed'], m['fill'], m['far']
        m['to_png'] = m['format'] == 'JPEG' and not opt.keep_format
        m['new'] = padded(m['pixels'], m['role'], m['level'], island, fill[0], fill[1], repeats)
        m['truth'] = blocks(colour(m['pixels']) * seed[..., None]) / m['count']
        before, after = (measure(m[k], m['role'], m['level'], seed, fill, m['truth'], reach) for k in ('pixels', 'new'))
        m['dirty'] = not is_clean(before, after)
        if opt.asked:       # exactly, unless the map is to stay a JPEG, which cannot be exact
            lossy = m['format'] == 'JPEG' and opt.keep_format
            old, new = (colour(m[k]).reshape(island.size, -1)[fill[0]].astype(np.int16) for k in ('pixels', 'new'))
            differs = peak(np.abs(old - new)) > (JPEG_RING if lossy else 0)
            before['not_as_asked_pct'] = 100 * int(differs.sum()) / max(1, len(differs))
            m['dirty'] |= before['not_as_asked_pct'] > (UNPADDED_MAX if lossy else 0)
        m['background'] = False
        if m['role'] == 'normal':
            m['holes'] = ~island & black(m['pixels'], m['level'])
            before['black_texels'] = int(m['holes'].sum())
            before['far_not_flat_pct'], larger = background(m, m['pixels'], m['format'], m['holes'])
            m['background'] = before['far_not_flat_pct'] > spare
            if larger:
                before['far_not_flat_pct'] = far_pct(m['holes'] & far, far)
                rebuilt = padded(m['pixels'], m['role'], m['level'], island, *larger)
                beyond = far.copy()
                beyond.reshape(-1)[larger[0]] = False
                colour(rebuilt)[beyond] = FLAT
                there = far if m['to_png'] else m['holes'] & far       # a PNG is checked exactly, so no JPEG noise may stay
                m['new'][there] = rebuilt[there]
            elif m['background'] or m['format'] == 'JPEG':
                m['stray'] = stray(m['pixels'], 'PNG', far, repeats)       # made flat exactly, JPEG noise included
            m['background'] = bool(m['background'] and not larger or before['black_texels'])
        m['before'] = before
    dirty = any(m['dirty'] for m in group)
    for m in group:
        if not dirty:       # the gutters are good: at most a normal map's black texels are filled and its background made flat
            m['new'] = (m['pixels'] if not m['background'] else m['new'] if m['to_png'] else
                        np.where(m['holes'][..., None], m['new'], m['pixels']))
        if 'stray' in m and (dirty or m['background']):
            colour(m['new'])[m['stray']] = FLAT
        before = m['before']
        after = dict(before) if m['new'] is m['pixels'] else measure(
            m['new'], m['role'], m['level'], m['seed'], m['fill'], m['truth'], reach)
        if m['new'] is not m['pixels']:
            after.update({k: 0. for k in ('far_not_flat_pct', 'not_as_asked_pct', 'black_texels') if k in before})
        rows.append(dict(map=m['name'], role=m['role'], format=m['format'], size=[shape[1], shape[0]],
                         island_pct=100 * float(island.mean()), islands_not_copied=int((island & ~m['seed']).sum()), notes=notes,
                         before=before, after=after, clean=not (m['dirty'] or m['background']), island_texels_changed=0))
    if not write or all(row['clean'] for row in rows):
        return rows, files      # a clean atlas is left alone: a trim sheet has real paint outside this ship's UVs
    for m, row in zip(group, rows):
        if np.array_equal(m['pixels'], m['new']):
            continue
        fmt = m['format'] if opt.keep_format else 'PNG'
        data, stored = saved(m['new'], fmt, m['icc'])       # check and measure what will really be stored
        if m['role'] == 'normal':
            pct, larger = background(m, stored, fmt, np.zeros(shape, bool))
            if fmt == 'JPEG' and pct > UNPADDED_MAX and not larger and not repeats:
                # A pad saved this often is too worn to be recognised by the next check: keep the asked one alone.
                colour(m['new'])[stray(m['new'], 'PNG', m['far'], repeats)] = FLAT
                data, stored = saved(m['new'], fmt, m['icc'])
                pct, larger = background(m, stored, fmt, np.zeros(shape, bool))
            row['after']['far_not_flat_pct'] = 0. if larger else pct
        changed = int((peak(m['pixels'] != stored) & island).sum())
        if changed and fmt != 'JPEG':
            raise PadError(f'{m["name"]}: {changed} island texels would change; nothing written')
        level = JPEG_BLACK if fmt == 'JPEG' or m['role'] == 'normal' else BLACK
        row['island_texels_changed'] = changed
        row['after'].update(measure(stored, m['role'], level, m['seed'], m['fill'], m['truth'], reach))
        files[m['key']] = (data, fmt)
    return rows, files


# ---------- a ship and the fleet ----------

def relinked(path, moved):
    """a glb's bytes with new map links ({old uri: (new uri, whether it is now a PNG)}), or None when it needs none; every
    other chunk is copied as it is"""
    if not moved:
        return None
    doc, offset = read_json_chunk(path)
    used = {}
    for image in doc.get('images', []):
        if image.get('uri') in moved:
            uri = image['uri']
            image['uri'], png = moved[uri]
            used[uri] = image['uri']
            if png and 'mimeType' in image:
                image['mimeType'] = 'image/png'
    if not used:
        return None
    relink_means(doc.get('nodes', []), used)
    data = json.dumps(doc, separators=(',', ':')).encode()
    data += b' ' * (-len(data) % 4)
    rest = path.read_bytes()[offset:]
    return struct.pack('<4sIII4s', b'glTF', 2, 20 + len(data) + len(rest), len(data), b'JSON') + data + rest


def write_all(plan):
    """write every {target: its bytes, or the file to copy}, or leave the disk as it was. All of it is written beside the
    targets first. Then each old file is moved aside and the new one put in its place, and all of that is undone when any
    step fails"""
    for target in plan:
        if target.exists() and not (target.is_file() and os.access(target, os.W_OK)):
            raise PadError(f'{target.name} is write protected, or not a file; nothing written')
    folders, spare, staged, done = [], [], {}, []

    def beside(target, data=b''):
        handle, name = tempfile.mkstemp(dir=target.parent)
        spare.append(Path(name))
        with open(handle, 'wb') as f:
            f.write(data)
        return spare[-1]

    try:
        for target, data in plan.items():
            for folder in [p for p in (target.parent, *target.parent.parents) if not p.exists()][::-1]:
                folder.mkdir()
                folders.append(folder)
            staged[target] = beside(target, data if isinstance(data, bytes) else data.read_bytes())
        for target, new in staged.items():
            old = None
            if target.exists():
                old = beside(target)
                os.replace(target, old)
                spare.remove(old)       # it holds the original now
                done.append((target, old))
            os.replace(new, target)
            if not old:
                done.append((target, None))
    except BaseException as e:
        lost = []
        for target, old in reversed(done):
            try:
                os.replace(old, target) if old else target.unlink()
            except OSError:
                lost.append(f'{target.name} (the original is {old.name})' if old else target.name)
        remove(spare, folders)
        if lost:
            raise PadError(f'{type(e).__name__}: {e}; these could not be put back: {", ".join(lost)}') from e
        raise
    remove([old for _, old in done if old], [])


def remove(files, folders):
    """temporary files, then the folders made for them; one that stays behind does no harm"""
    for act, path in [(Path.unlink, p) for p in files] + [(Path.rmdir, p) for p in folders[::-1]]:
        try:
            act(path)
        except OSError:
            pass


def save_ship(folder, out, found, docs, links, files, shared):
    """write the padded maps and the relinked glbs, all of them or none; returns the names written. shared: {map outside the
    ship folder: its place in the staged fleet}, copied in the same step unless another ship brought it already"""
    renames, plan = {}, {}
    for key, (data, fmt) in files.items():
        target = key.with_suffix('.png') if fmt == 'PNG' and key.suffix.lower() != '.png' else key
        if target != key:
            if target.exists():
                raise PadError(f'{target.name} already exists beside {key.name}; move it or use --keep-format')
            renames[key] = target
        if str(target).casefold() in (str(t).casefold() for t in plan):
            raise PadError(f'two maps would both be written as {target.name}; rename one or use --keep-format')
        plan[target] = data
    # A link is written from the map's own place in the ship folder. One that left the folder and came back by the ship's
    # name, or went through a folder link, would miss it in a copy.
    moved = {}
    for uri, key in links.items():
        if key.is_relative_to(folder):
            new = renames.get(key, key).relative_to(folder).as_posix()
            if key in renames or out != folder and (
                    os.path.normpath(local(uri)).replace(os.sep, '/').casefold() != new.casefold()):
                moved[uri] = quote(new), key in renames
    glbs = {path: relinked(path, moved) for path, _, _ in docs}
    if out != folder:       # the rest of the folder, so the copy loads and can be checked by itself
        plan.update((key, None) for key in found
                    if key not in files and not isinstance(key, str) and key.is_relative_to(folder))
    plan.update((path, data) for path, data in glbs.items() if data or out != folder)
    copies = {out / source.relative_to(folder): source if data is None else data for source, data in plan.items()}
    with WRITING:
        write_all({**{target: source for source, target in shared.items() if not target.exists()}, **copies})
    return [t.relative_to(folder).as_posix() for t in plan], [f'{k.name} is no longer used' for k in renames if out == folder]


def pad_ship(folder, opt, users, out=None):
    """the report of one ship; users: map_users of it and the ships beside it; out: where to write (the ship folder itself
    for --in-place), None to only check"""
    folder = Path(folder).resolve()
    ship = dict(ship=folder.name, maps=[], notes=[])
    try:
        if not folder.is_dir():
            raise PadError('no such folder')
        found, docs, links = read_ship(folder)
        outside = [k for k in found if not isinstance(k, str) and not k.is_relative_to(folder)]
        shared = {k for k in found if not isinstance(k, str) and users.get(k, set()) - {folder}} | set(outside)
        if out is not None and not opt.in_place:
            root = opt.fleet and opt.fleet.resolve()
            for key in sorted(shared):
                name = os.path.relpath(key, folder).replace(os.sep, '/')
                if not root:
                    raise PadError(f'{name} is shared with other ships; stage them together with --fleet, which keeps shared '
                                   'maps as they are and copies them; nothing written')
                if key in outside and not key.is_relative_to(root):
                    raise PadError(f'{name} is outside the fleet folder, so the copy would not load; nothing written')
                others = users.get(key, set()) - opt.staged
                if others:
                    raise PadError(f'{name} is also used by {sorted(others)[0].name}, which is not in the fleet folder; '
                                   'run --fleet on the folder that holds both; nothing written')
            for uri, key in links.items():
                if key in outside and (os.path.normpath(out / local(uri)).casefold()
                                       != str(opt.out_dir / key.relative_to(root)).casefold()):
                    raise PadError(f'{uri} is reached through a link, so the copy would not load; nothing written')
            ship['shared'] = [k.relative_to(root).as_posix() for k in outside]
        atlases = {}
        for key, row in found.items():
            name = key if isinstance(key, str) else os.path.relpath(key, folder).replace(os.sep, '/')
            roles = row['roles']
            skip = ('an emission map: its gutters stay black' if 'emission' in roles else
                    'shared with other ships' if key in shared else
                    'not a base, ORM or normal map' if not roles else
                    'no UV triangle uses it' if not row['uses'] else None)
            role = next((r for r in ('normal', 'base', 'orm') if r in roles), 'emission' if roles else 'other')
            if skip:
                check_map(key, row, docs)
                ship['maps'].append(dict(map=name, role=role, skipped=skip))
                continue
            if 'normal' in roles and len(roles) > 1:
                raise PadError(f'{name} is used as a normal map and as a colour or ORM map')
            size = load_size(key, row, docs)
            atlases.setdefault((frozenset(row['uses']), size), []).append(dict(row, key=key, name=name, role=role))
        files = {}
        for group in atlases.values():
            for m in group:
                m['pixels'], m['format'], m['icc'] = load_map(m['key'], m, docs)
                if m['role'] == 'normal' and m['pixels'].shape[2] < 3:
                    raise PadError(f'{m["name"]} is a normal map without three colours')
                m['level'] = BLACK if m['format'] == 'PNG' and m['role'] != 'normal' else JPEG_BLACK
            rows, new = pad_atlas(group, docs, opt, out is not None)
            group.clear()
            ship['maps'] += rows
            files.update(new)
        inside = [k for k in files if isinstance(k, str)]
        for key in inside:
            del files[key]
            ship['notes'].append(f'{key} is stored inside the glb and was not rewritten')
            row = next(m for m in ship['maps'] if m['map'] == key)
            row.update(after=dict(row['before']), island_texels_changed=0)
        measured = [m for m in ship['maps'] if 'clean' in m]
        if not measured:
            ship['notes'].append('no base, ORM or normal map to pad')
        ship['status'] = 'clean' if all(m['clean'] for m in measured) else 'needs padding'
        for m in measured:
            for k, text in (('far_not_flat_pct', 'background past the pad was not flat'),
                            ('not_as_asked_pct', 'asked pad was not there yet')):
                if m['before'].get(k) and not m['clean']:
                    ship['notes'].append(f'{m["map"]}: {m["before"][k]:.2f}% of the {text}')
            if m['before'].get('black_texels'):
                ship['notes'].append(f'{m["map"]}: {m["before"]["black_texels"]} black texels outside its islands')
        if out is not None:
            ship['written'], notes = save_ship(folder, folder if opt.in_place else out, found, docs, links, files, {
                key: opt.out_dir / name for key, name in zip(outside, ship.get('shared', []))})
            ship['notes'] += notes
            if all(m['clean'] or m['map'] not in inside for m in measured):
                ship['status'] = 'written' if files else 'clean'
    except PadError as e:
        ship.update(status='error', error=str(e))
    except (*BAD_DATA, MemoryError) as e:
        ship.update(status='error', error=f'{type(e).__name__}: {e}')
    return ship


def load_size(key, row, docs):
    """a map's size from its header, to group the maps of one atlas before any is decoded"""
    if isinstance(key, str):
        return load_map(key, row, docs)[0].shape[:2]
    try:
        with Image.open(key) as im:
            return im.size[::-1]
    except BAD_DATA as e:
        raise PadError(f'{key.name} cannot be read: {type(e).__name__}: {e}') from e


def show(ship):
    print(f'{ship["ship"]}: {ship.get("error") or ship["status"]}')
    rows = [m for m in ship['maps'] if 'clean' in m]
    if rows:
        print(f'  {"map":<44} {"unpadded 1..2":>15} {"unpadded 3..16":>16} {"mip 3 wrong area":>18} {"edge error":>14}')
    for m in rows:
        b, a = m['before'], m['after']
        print(f'  {m["map"]:<44} ' + ' '.join(f'{b[k]:6.2f} to {a[k]:5.2f}' + unit for k, unit in (
            ('ring_1_2_unpadded_pct', '%'), ('band_3_16_unpadded_pct', '% '), ('mip3_wrong_pct', '%  '), ('mip3_edge_error', '')))
            + (f'  {m["island_texels_changed"]} island texels re-encoded' if m['island_texels_changed'] else ''))
    for m in ship['maps']:
        if 'skipped' in m:
            print(f'  {m["map"]:<44} skipped: {m["skipped"]}')
    for note in dict.fromkeys(ship['notes'] + [n for m in rows for n in m['notes']]):
        print(f'  note: {note}')


def show_fleet(ships):
    print(f'{"ship":<20} {"status":<14} {"maps":>4} {"unpadded 1..2":>17} {"unpadded 3..16":>17} {"mip 3 wrong area":>17}')
    for s in ships:
        rows = [m for m in s['maps'] if 'clean' in m]
        cells = ''
        if rows and 'error' not in s:
            cells = f'{len(rows):4d} ' + ' '.join(
                f'{max(m["before"][k] for m in rows):6.2f} to {max(m["after"][k] for m in rows):5.2f}%'
                for k in ('ring_1_2_unpadded_pct', 'band_3_16_unpadded_pct', 'mip3_wrong_pct'))
        print(f'{s["ship"]:<20} {s["status"]:<14} {cells or s.get("error", "")}')
    print('Each column is the worst map of the ship, before to after padding.')


def fleet(root, opt):
    folders = ship_folders(root)
    users = map_users(opt.beside)

    def one(folder):
        try:
            if not any(p.suffix.lower() == '.glb' for p in folder.iterdir()):
                return dict(ship=folder.name, status='skipped', error='no .glb in this folder', maps=[], notes=[])
        except OSError as e:
            return dict(ship=folder.name, status='error', error=f'{type(e).__name__}: {e}', maps=[], notes=[])
        return dict(pad_ship(folder, opt, users, opt.out_dir / folder.name if opt.out_dir else None), ship=folder.name)

    with ThreadPoolExecutor(opt.jobs) as pool:
        return list(pool.map(one, folders))


def arguments(argv):
    parser = argparse.ArgumentParser(description='Pad the UV gutters of exported ship maps. Checks only unless told to write.')
    parser.add_argument('ship_dir', nargs='?', type=Path)
    parser.add_argument('--fleet', type=Path, metavar='SHIPS_ROOT')
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument('--check-only', action='store_true', help='measure and write nothing (the default)')
    mode.add_argument('--out-dir', type=Path)
    mode.add_argument('--in-place', action='store_true')
    parser.add_argument('--pad', type=int, help=f'texels to pad around every island (default {PAD})')
    parser.add_argument('--fill-all', action='store_true', help='pad every empty texel, however far from an island')
    parser.add_argument('--keep-format', action='store_true', help='re-encode a JPEG as JPEG (its island texels change)')
    parser.add_argument('--json', type=Path)
    parser.add_argument('--jobs', type=int, default=1, help='ships at once with --fleet (about 1.5 GB each at 4096)')
    opt = parser.parse_args(argv)
    if (opt.ship_dir is None) == (opt.fleet is None):
        parser.error('give one ship folder, or --fleet SHIPS_ROOT')
    if opt.fleet and opt.in_place:
        parser.error('--fleet works with --check-only or --out-dir, never --in-place')
    opt.asked = opt.pad is not None or opt.fill_all
    opt.pad = PAD if opt.pad is None else opt.pad
    if opt.pad < 1 or opt.jobs < 1:
        parser.error('--pad and --jobs must be at least 1')
    source = opt.fleet or opt.ship_dir
    if not source.is_dir():
        parser.error(f'no such folder: {source}')
    try:
        # Every ship that may share a map: a ship folder can be a link, so look beside the link and beside the real folder.
        ships = ship_folders(source) if opt.fleet else [source]
        opt.staged = {p.resolve() for p in ships}
        opt.beside = sorted({p for near in {place.parent for ship in ships for place in (
            Path(os.path.abspath(ship)), ship.resolve())} for p in ship_folders(near)})
        sources = [source.resolve(), *opt.staged]
        if opt.out_dir:
            # Once, before any ship runs: Windows gives a strange path for a folder that another ship is just taking back.
            there = opt.out_dir.resolve()
            if any(there.is_relative_to(here) or here.is_relative_to(there) for here in sources):
                parser.error('--out-dir must be outside the source folder')
            if os.path.lexists(opt.out_dir) and any(opt.out_dir.iterdir()):
                parser.error(f'--out-dir must be new or empty, and {opt.out_dir} is not')
            made = []       # a folder that cannot be made is told now, not after every ship is measured
            try:
                for path in [p for p in (there, *there.parents) if not p.exists()][::-1]:
                    path.mkdir()
                    made.append(path)
            except OSError as e:
                parser.error(f'--out-dir {opt.out_dir} cannot be made: {e}')
            finally:
                remove([], made)
            opt.out_dir = there
        if opt.json:        # a map or a glb must never be replaced by the report
            opt.json = report = opt.json.resolve()
            if report.suffix.lower() != '.json' or report.is_dir():
                parser.error('--json must name a .json file')
            if any(f and report.is_relative_to(f.resolve()) for f in (*sources, opt.out_dir)):
                parser.error('--json must be outside the ship folder and the output folder')
            if not report.parent.is_dir():
                parser.error(f'no such folder for --json: {report.parent}')
            new = not report.exists()
            with report.open('ab'):     # a name or a file that cannot be written is told now, not after the ship is written
                pass
            if new:
                report.unlink()
    except (OSError, ValueError) as e:
        parser.error(str(e))
    return opt


def main(argv=None):
    opt = arguments(argv)
    if opt.fleet:
        ships = fleet(opt.fleet, opt)
        show_fleet(ships)
    else:
        ships = [pad_ship(opt.ship_dir, opt, map_users(opt.beside), opt.ship_dir if opt.in_place else opt.out_dir)]
        show(ships[0])
    if opt.json:
        report = dict(tool='pad_gutters', pad='all' if opt.fill_all else opt.pad,
                      mode='in-place' if opt.in_place else 'out-dir' if opt.out_dir else 'check-only', ships=ships)
        try:
            with atomic_output(opt.json) as f:
                f.write(json.dumps(report, indent=1).encode())
        except OSError as e:
            print(f'the report could not be written: {e}', file=sys.stderr)
            return 2
    if not opt.fleet and ships[0]['status'] == 'error':
        return 2
    return int(any(s['status'] in ('needs padding', 'error') for s in ships))


if __name__ == '__main__':
    sys.exit(main())
