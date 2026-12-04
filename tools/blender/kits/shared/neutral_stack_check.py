"""Read the neutral paint that survived export, without Blender."""
from io import BytesIO

import numpy as np
from PIL import Image

from neutral_stack import COLUMN, GRID, MARKINGS, PROFILES


def paint_problems(g, blob, material, slots):
    """Quiet metal fields have no paint-only seam, mottle, or grain in any map."""
    cols, rows, pad = GRID
    failures = []
    for role,slot in slots.items():
        if slot is None:
            failures.append(f'{material} lost its {role} map')
            continue
        tex = g['textures'][slot['index']]['source']
        view = g['bufferViews'][g['images'][tex]['bufferView']]
        start = view.get('byteOffset',0)
        with Image.open(BytesIO(blob[start:start+view['byteLength']])) as im:
            w,h = im.width//cols, im.height//rows
            for zone,column in COLUMN.items():
                if zone in MARKINGS:
                    continue
                for row,profile in enumerate(PROFILES):
                    lo = .53 if profile=='shelter' else .29 if profile!='field' else .01
                    hi = .71 if profile=='paired' else .99
                    x,y = column*w,(rows-1-row)*h
                    rect = (x+round(w*(pad+lo*(1-2*pad))),y+round(h*pad),
                            x+round(w*(pad+hi*(1-2*pad))),y+round(h*(1-pad)))
                    pixels = np.asarray(im.crop(rect).convert('RGB'))
                    if np.max(np.ptp(pixels,axis=(0,1)))>3:
                        failures.append(f'{material} {role} has an unsupported line or grain in {zone}/{profile}')
    return failures


def uv_problems(uvs, triangles):
    """Triangles must never read across neighboring material profiles."""
    cols,rows,pad = GRID
    coords = np.asarray(uvs)*[cols,rows]
    cells = np.floor(coords).astype(int)
    used = cells[triangles]
    if np.any(used!=used[:,:1,:]) or np.any((coords-cells)<pad-.002) or np.any((coords-cells)>1-pad+.002):
        return ['paint crossed a trim cell or reached an unfitted edge']
    return []
