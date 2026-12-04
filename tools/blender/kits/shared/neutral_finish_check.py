"""Measure unmasked albedo at the two review-camera sampling rates."""
import numpy as np
from PIL import Image


def albedo_noise(image, repeat_world):
    """The repeating albedo carries no plate, joint or recess masks.

    Those signals live on mesh colors, so every departure from this trim's
    mean is unmasked noise. Sample at twice the 1080p focus-plane pixel density
    to also cover near faces. RMS catches mottling and the tail catches sparse
    specks that can pass RMS.
    """
    rows = []
    image = image.convert('RGB')
    for cam, rate, rms_limit, delta, share_limit in ((26,100,8,16,.04), (170,16,2,5,.005)):
        span = min(image.width,image.height,max(1,round(repeat_world*rate)))
        rgb = np.asarray(image.resize((span,span),Image.Resampling.BOX),dtype=np.float32)
        dev = rgb - rgb.mean(axis=(0,1))
        rms = float(np.sqrt((dev**2).mean(axis=(0,1))).max())
        share = float((np.abs(dev).max(axis=2)>delta).mean())
        rows.append((cam,rms,share,rms_limit,share_limit))
    return rows


def problems(rows):
    return [f'cam {cam} unmasked albedo noise: RMS {rms:.2f}/{rms_limit}, share {share:.2%}/{share_limit:.2%}'
            for cam,rms,share,rms_limit,share_limit in rows if rms>rms_limit or share>share_limit]


def selftest():
    clean = np.full((256,256,3),120,dtype=np.uint8)
    blotch = clean.copy()
    blotch[40:120,15:112] = 55
    speckle = clean.copy()
    speckle[::4,::4] = 100
    if problems(albedo_noise(Image.fromarray(clean),2.56)):
        raise AssertionError('flat unmasked neutral trim failed')
    if len(problems(albedo_noise(Image.fromarray(blotch),2.56))) != 2:
        raise AssertionError('unmasked blotch passed a review camera')
    specks = albedo_noise(Image.fromarray(speckle),2.56)
    _,rms,share,rms_limit,share_limit = specks[0]
    if not (rms<rms_limit and share>share_limit and problems(specks)):
        raise AssertionError('sparse speckle passed the unmasked albedo share check')
    print('PASS neutral finish selftest: rejects unmasked blotch and sparse speckle')
