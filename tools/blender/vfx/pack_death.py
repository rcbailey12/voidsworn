"""Pack rendered gas, measured image motion, and optical thickness into 4x4 atlases.

ComfyUI Python pack_death.py BAKE_OUT GODOT_ATLAS_DIR
Flow RG is forward UV displacement; BA is backward, encoded +/- .125 per frame.
Thickness is optical depth from Cycles alpha, lit G is directional key response.
"""
import hashlib, json, pathlib, sys
import numpy as np
from PIL import Image, ImageFilter


def blur(x):
    return (x+np.roll(x,1,0)+np.roll(x,-1,0)+np.roll(x,1,1)+np.roll(x,-1,1))/5
def warp(x,u,v):
    yy,xx=np.indices(x.shape); xx=np.clip(xx+u,0,x.shape[1]-1.001); yy=np.clip(yy+v,0,x.shape[0]-1.001)
    xi=xx.astype(int); yi=yy.astype(int); xf=xx-xi; yf=yy-yi
    return (x[yi,xi]*(1-xf)+x[yi,xi+1]*xf)*(1-yf)+(x[yi+1,xi]*(1-xf)+x[yi+1,xi+1]*xf)*yf
def flow(aa,bb):
    # Coarse-to-fine Horn-Schunck, symmetric forward/backward image motion.
    u=v=None
    for n in [24,48,96,192]:
        x=np.array(Image.fromarray(aa).resize((n,n),Image.Resampling.BILINEAR),dtype=np.float32)/255
        y=np.array(Image.fromarray(bb).resize((n,n),Image.Resampling.BILINEAR),dtype=np.float32)/255
        if u is None: u=np.zeros_like(x); v=np.zeros_like(x)
        else:
            u=np.array(Image.fromarray(u).resize((n,n),Image.Resampling.BILINEAR))*2
            v=np.array(Image.fromarray(v).resize((n,n),Image.Resampling.BILINEAR))*2
        for _ in range(3):
            yw=warp(y,u,v); gy,gx=np.gradient((x+yw)*.5); dt=yw-x; du=np.zeros_like(x); dv=np.zeros_like(x)
            for __ in range(28):
                ub=blur(du); vb=blur(dv); q=(gx*ub+gy*vb+dt)/(.008+gx*gx+gy*gy); du=ub-gx*q; dv=vb-gy*q
            u+=du; v+=dv
    return np.stack([u/n,v/n],axis=-1)

def cell_images(folder, blur_px):
    images = []
    for i in range(16):
        with Image.open(folder / ('lit_%02d.png' % i)) as frame:
            image = frame.convert('RGBA')
            images.append(image.filter(ImageFilter.GaussianBlur(blur_px)) if blur_px else image)
    tile = images[0].width
    if any(im.size != (tile, tile) for im in images):
        raise ValueError(f'{folder}: expected 16 square frames of one size')
    return images


def resize_atlas(image, pixels, channel):
    """Only color uses alpha weighting. Motion A, for example, is backward vertical flow."""
    size = (pixels, pixels)
    if image.size == size:
        return image
    if channel == 'color':
        return image.resize(size, Image.Resampling.BILINEAR)
    return Image.merge('RGBA', [band.resize(size, Image.Resampling.BILINEAR) for band in image.split()])


def make_atlases(folder, blur_px=2.0, levels=6, cell_size=None, use_detail=False, compute_flow=True):
    """One fixed-camera sequence in the death layout. The pilot can keep hard edges and fine colour."""
    imgs = cell_images(folder, blur_px)
    tile = imgs[0].width
    cell = cell_size or tile
    atlases = [Image.new('RGBA', (cell * 4, cell * 4)) for _ in range(3)]
    alphas = [np.array(im.getchannel('A')) for im in imgs]
    if compute_flow:
        # On solid panes, the lit face and its edges move even when the silhouette overlaps itself.
        # The original gas pass still measures the alpha silhouette alone.
        signal = [np.uint8(a * (.68 + .32 * np.array(im.convert('L'), dtype=np.float32) / 255))
                  for im, a in zip(imgs, alphas)] if use_detail else alphas
        forwards = [flow(signal[i], signal[min(i + 1, 15)]) for i in range(16)]
        backwards = [flow(signal[i], signal[max(i - 1, 0)]) for i in range(16)]
    neutral_motion = Image.new('RGBA', (cell, cell), (127, 127, 127, 127))
    for i, im in enumerate(imgs):
        raw = np.array(im, dtype=np.float32) / 255
        alpha = raw[:, :, 3]
        lum = raw[:, :, :3].mean(2)
        if levels:
            # Reduced frequency and a gentle six-level grade, no fine flame detail.
            raw[:, :, :3] = np.floor(raw[:, :, :3] * levels + .5) / levels
        color = Image.fromarray(np.uint8(np.clip(raw, 0, 1) * 255))
        if compute_flow:
            components = [np.array(Image.fromarray(field[:, :, j]).resize((cell, cell)))
                          for field in (forwards[i], backwards[i]) for j in range(2)]
            motion = Image.fromarray(np.uint8(np.clip(np.stack(components, -1) / .25 + .5, 0, 1) * 255))
        else:
            motion = neutral_motion
        tau = -np.log(np.maximum(1 - alpha, .005)) / 5.3
        thick = Image.fromarray(np.uint8(np.clip(np.stack([tau, lum, alpha, alpha], -1), 0, 1) * 255))
        if cell != tile:
            color = resize_atlas(color, cell, 'color')
            thick = resize_atlas(thick, cell, 'thickness')
        xy = ((i % 4) * cell, (i // 4) * cell)
        for atlas, image in zip(atlases, (color, motion, thick)):
            atlas.paste(image, xy)
    info = dict(frames=16, grid=4, tile=tile, flow_range_uv=.125 if compute_flow else 0.0,
                max_alpha=int(max(x.max() for x in alphas)), nonempty_frames=int(sum(x.max() > 0 for x in alphas)))
    return atlases, info


def write_import(target, resource):
    # Motion BA is data, not transparency. No alpha repair, lossy compression or cross-cell mipmaps.
    cache = 'res://.godot/imported/' + target.name + '-' + hashlib.md5(resource.encode()).hexdigest() + '.ctex'
    target.with_suffix('.png.import').write_text(
        '[remap]\nimporter="texture"\ntype="CompressedTexture2D"\npath="' + cache +
        '"\n\n[deps]\nsource_file="' + resource + '"\ndest_files=["' + cache +
        '"]\n\n[params]\ncompress/mode=0\ncompress/normal_map=0\nmipmaps/generate=false\n'
        'process/fix_alpha_border=false\nprocess/premult_alpha=false\nprocess/hdr_as_srgb=false\ndetect_3d/compress_to=0\n',
        encoding='utf-8')


def write_atlases(atlases, folder, kind, resource_dir, pixels=None, import_color=False):
    folder.mkdir(parents=True, exist_ok=True)
    targets = {}
    for atlas, suffix in zip(atlases, ('color', 'flow', 'thickness')):
        target = folder / (kind + '_' + suffix + '.png')
        if pixels is not None:
            atlas = resize_atlas(atlas, pixels, suffix)
        atlas.save(target)
        if suffix != 'color' or import_color:
            write_import(target, resource_dir + '/' + target.name)
        targets[suffix] = target
    return targets


def main():
    src, dst = map(pathlib.Path, sys.argv[1:3])
    metadata = {}
    bands = {'small': 1024, 'cruiser': 1536, 'capital': 2048}
    for kind in ('flash', 'vent', 'cool'):
        atlases, metadata[kind] = make_atlases(src / kind)
        for band, pixels in bands.items():
            write_atlases(atlases, dst / band, kind, 'res://fx/atlases/death/' + band, pixels)
    metadata['source'] = json.loads((src / 'bake.json').read_text())
    metadata['size_classes'] = bands
    (dst / 'bake_manifest.json').write_text(json.dumps(metadata, indent=2) + '\n')
    print(json.dumps(metadata, indent=2))


if __name__ == '__main__':
    main()
