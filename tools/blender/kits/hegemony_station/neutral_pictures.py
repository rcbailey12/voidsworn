"""Compose the Board's labelled in-engine pilot rows and preserve provenance."""
import hashlib
from pathlib import Path
import sys

from PIL import Image, ImageDraw, ImageFont

REPO = Path(__file__).resolve().parents[4]
sys.path.insert(0,str(REPO/'tools'))
from picture_provenance import Review

ASSETS = ('station_T2','station_outpost','station_T2_broken')


def candidate_frame(code,cam):
    return f'{code}_cam26' if cam == 26 else f'{code}_{cam}'


def native_close(raw,out,code):
    review = Review('pre-merge capture')
    frame = review.open(raw/(candidate_frame(code,26)+'.png')).convert('RGB')
    if frame.size != (1920,1080):
        raise ValueError(f'{code}: expected a native 1920x1080 cam 26 frame, got {frame.size}')
    draw = ImageDraw.Draw(frame)
    font = ImageFont.truetype('C:/Windows/Fonts/consola.ttf',24)
    draw.text((18,14),f'{code} | Cam 26 | pilot bake, not installed',font=font,
              fill='#f6ead8',stroke_width=2,stroke_fill='#10161d')
    review.save(frame,out/f'{code}_cam26_native.png')


def sheet(raw,out,name,items,notes):
    review = Review('pre-merge capture')
    page = Image.new('RGB',(1280,720),'#10161d')
    draw = ImageDraw.Draw(page)
    font = ImageFont.truetype('C:/Windows/Fonts/consola.ttf',21)
    small = ImageFont.truetype('C:/Windows/Fonts/consola.ttf',17)
    draw.text((20,13),name+' | pilot bake, not installed',font=font,fill='#f6ead8')
    width = 1280//len(items)
    for i,(file,label) in enumerate(items):
        tile = review.open(raw/(file+'.png')).convert('RGB')
        tile.thumbnail((width,578),Image.Resampling.LANCZOS)
        left = i*width+(width-tile.width)//2
        page.paste(tile,(left,65+(578-tile.height)//2))
        draw.text((i*width+18,45),label,font=small,fill='#e6c39c')
    for i,note in enumerate(notes):
        draw.text((18,655+20*i),note,font=small,fill='#bbc7d3')
    review.save(page,out/(name+'.png'))


def main(raw,out,baseline):
    out.mkdir(parents=True,exist_ok=True)
    sha = hashlib.sha256(baseline.read_bytes()).hexdigest()[:12]
    for code in ASSETS:
        native_close(raw,out,code)
    sheet(raw,out,'station_cam26_index',[(candidate_frame(code,26),code) for code in ASSETS],
          ['Matched close views | See each native 1920x1080 file for hull detail'])
    for cam in (26,170):
        sheet(raw,out,f'station_T2_compare_{cam}',[(f'installed_{cam}',f'Cam {cam} | installed station_T2'),
              (candidate_frame('station_T2',cam),f'Cam {cam} | neutral station_T2')],
              [f'Fixed camera and lighting | Installed source GLB {sha}'])
        sheet(raw,out,f'station_variants_{cam}',[(candidate_frame('station_outpost',cam),f'Cam {cam} | station_outpost'),
              (candidate_frame('station_T2_broken',cam),f'Cam {cam} | station_T2_broken')],
              ['Source scale | The outpost is later fitted to its own blocked hexes'])
    sheet(raw,out,'station_T2_damage',[('station_hit','Hit | Cam 26 | fitted metal breach'),
          ('station_death','Death | Cam 170 | shared death cut, cooled')],
          ['Damage test on the pilot mesh | No change to battle behaviour'])
    for code in ASSETS:
        sheet(raw,out,code+'_anchors',[(code+'_anchors',code+' | 0 off hull')],
              ['Coral breach / aquamarine dock / white lamps / blue RCS'])


if __name__=='__main__':
    main(*map(Path,sys.argv[1:]))
