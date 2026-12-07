# Issue 3095 (R556, RULEBOOK 1.2): every 720 px sheet gets full-size close crops beside it, because small sheets hid detail.
# Plain Python with Pillow and numpy. A sheet tool calls save_with_crops in place of its own sheet save:
#   save_with_crops(PICTURES, sheet, '<out>/X_sheet.jpg', [('label', full_size_image), ...], quality=90)
# (save_crops writes only the crops, for a sheet a tool saves its own way.)
# It saves the sheet as before, then each source picture at its own full size, cropped to what is on it (the backdrop
# trimmed away), as '<out>/X_sheet_full_<label>.jpg', stamped from the same source pictures as the sheet.
import os
import re

import numpy as np
from PIL import Image

MIN_SIDE = 240  # a crop smaller than this is no closer than the sheet itself, and too small for the provenance strip


def content_box(im, pad=16, tol=10):
    """the box around everything that is not the backdrop (the corner colour), padded; the whole picture if all backdrop"""
    a = np.asarray(im.convert('RGB'), dtype=np.int16)
    bg = np.median(np.stack([a[0, 0], a[0, -1], a[-1, 0], a[-1, -1]]), axis=0)
    mask = (np.abs(a - bg).max(axis=2) > tol)
    if not mask.any():
        return (0, 0, im.width, im.height)
    ys, xs = np.nonzero(mask)
    return (max(0, int(xs.min()) - pad), max(0, int(ys.min()) - pad),
            min(im.width, int(xs.max()) + 1 + pad), min(im.height, int(ys.max()) + 1 + pad))


def crop_path(sheet_path, label):
    stem, _ = os.path.splitext(sheet_path)
    return '%s_full_%s.jpg' % (stem, re.sub(r'[^A-Za-z0-9]+', '_', label).strip('_').lower() or 'view')


def save_with_crops(pictures, sheet, path, crops, sources=(), **options):
    """save the sheet, then one full-size close crop per (label, image); returns the crop paths written"""
    srcs = list(sources) + [s for s in pictures.sources if s not in sources]
    pictures.save(sheet, path, sources=srcs, **options)
    return save_crops(pictures, path, crops, srcs, quality=options.get('quality', 92))


def save_crops(pictures, path, crops, sources=(), quality=92):
    """the full-size close crops for a sheet already saved at path, stamped from that sheet's source pictures"""
    srcs = list(sources) + [s for s in pictures.sources if s not in sources]
    written = []
    for label, im in crops:
        if im is None:
            continue
        im = im.convert('RGB') if im.mode != 'RGB' else im
        c = im.crop(content_box(im))
        if min(c.size) < MIN_SIDE:
            print('[full crops] %s: %s is %dx%d, no larger than the sheet shows it; skipped' % (os.path.basename(path), label, *c.size))
            continue
        out = crop_path(path, label)
        pictures.save(c, out, sources=srcs, quality=max(92, quality))
        written.append(out)
        print('[full crops] wrote', out, c.size)
    return written
