"""Compose the Board's labelled in-engine pilot rows and preserve provenance."""
import hashlib
from pathlib import Path
import sys

from PIL import Image, ImageDraw, ImageFont

REPO = Path(__file__).resolve().parents[4]
sys.path.insert(0,str(REPO/'tools'))
from picture_provenance import Review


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
    for cam in (26,170):
        sheet(raw,out,f'station_T2_compare_{cam}',[(f'installed_{cam}',f'Cam {cam} | installed station_T2'),
              (f'station_T2_{cam}',f'Cam {cam} | neutral station_T2')],
              [f'Fixed camera and lighting | Installed source GLB {sha}'])
        sheet(raw,out,f'station_variants_{cam}',[(f'station_outpost_{cam}',f'Cam {cam} | station_outpost'),
              (f'station_T2_broken_{cam}',f'Cam {cam} | station_T2_broken')],
              ['Source scale | The outpost is later fitted to its own blocked hexes'])
    sheet(raw,out,'station_T2_damage',[('station_hit','Hit | Cam 26 | fitted metal breach'),
          ('station_death','Death | Cam 170 | shared death cut, cooled')],
          ['Damage test on the pilot mesh | No change to battle behaviour'])
    for code in ('station_T2','station_outpost','station_T2_broken'):
        sheet(raw,out,code+'_anchors',[(code+'_anchors',code+' | 0 off hull')],
              ['Coral breach / aquamarine dock / white lamps / blue RCS'])


if __name__=='__main__':
    main(*map(Path,sys.argv[1:]))
