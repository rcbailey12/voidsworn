"""Check unmasked neutral finish at the two review-camera sampling rates."""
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


def grain_problems(image, repeat_world, role, *, mipmapped=True):
    """Reject pixel-scale variation on otherwise unmasked steel.

    Sample a 1080p, 45-degree camera's focus plane using a pixel box as a
    mip footprint. The level-zero path models the old station import with
    bilinear samples at four phases. Test edges, not the whole tile mean:
    large mottles remain the job of albedo_noise(). Normal XY are the two
    sampled BC5 channels, and roughness is the green channel of packed ORM.
    Limits are in 8-bit map units, calibrated against the approved S2 trim.
    """
    channels, near, far = {
        'albedo': ((0,1,2),(5,10),(1.5,5)),
        'orm': ((1,),(9,17),(2.5,9)),
        'normal': ((0,1),(1.5,5),(.8,3)),
    }[role]
    label = 'roughness' if role == 'orm' else role
    image = image.convert('RGB')
    failures = []
    for cam,rate,limits,share_limit in ((26,50,near,.02),(170,8,far,.005)):
        span = min(image.width,image.height,max(3,round(repeat_world*rate)))
        if mipmapped:
            samples = (image.resize((span,span),Image.Resampling.BOX),)
        else:
            x,y = image.width/span,image.height/span
            samples = (image.transform((span,span),Image.Transform.AFFINE,(x,0,dx*x,0,y,dy*y),
                                      Image.Resampling.BILINEAR)
                       for dx,dy in ((0,0),(0,.35),(.35,0),(.35,.35)))
        rms,share = 0.,0.
        rms_limit,delta = limits
        for sample in samples:
            rgb = np.asarray(sample,dtype=np.float32)[:,:,channels]
            dev = rgb - sum(np.roll(rgb,step,axis) for step in (-1,1) for axis in (0,1))*.25
            rms = max(rms,float(np.sqrt((dev**2).mean(axis=(0,1))).max()))
            share = max(share,float((np.abs(dev).max(axis=2)>delta).mean()))
        if rms>rms_limit or share>share_limit:
            failures.append(f'cam {cam} high-frequency {label}: RMS {rms:.2f}/{rms_limit}, share {share:.2%}/{share_limit:.2%}')
    return failures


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
    # Tiny mill pits are valid detail only when the camera sees a footprint,
    # not a raw level-zero texel. Exercise that distinction in every map.
    pits = np.random.default_rng(2486).random((512,512)) < .28
    for role,channel,depth in (('albedo',0,72),('orm',1,115),('normal',0,26)):
        if grain_problems(Image.fromarray(clean),5.12,role):
            raise AssertionError('flat '+role+' failed the grain check')
        grain = clean.copy()
        grain[::2,::2,channel] = 24
        if not grain_problems(Image.fromarray(grain),5.12,role):
            raise AssertionError('screen-size '+role+' grain passed')
        subpixel = np.full((512,512,3),128,dtype=np.uint8)
        subpixel[:,:,channel][pits] -= depth
        im = Image.fromarray(subpixel)
        if grain_problems(im,.96,role) or not grain_problems(im,.96,role,mipmapped=False):
            raise AssertionError('grain check missed the mip filtering difference in '+role)
    print('PASS neutral finish selftest: rejects unmasked blotches and albedo, roughness and normal grain')
