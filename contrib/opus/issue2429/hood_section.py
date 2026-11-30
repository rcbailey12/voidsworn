import sys, importlib.util, os
import bpy
from mathutils import Vector
from PIL import Image, ImageDraw, ImageFont
def load(root):
    sp = importlib.util.spec_from_file_location('p'+str(abs(hash(root))), os.path.join(root,'tools/blender/kits/voidsworn/parts.py'))
    m = importlib.util.module_from_spec(sp); sp.loader.exec_module(m); return m
F=ImageFont.truetype('/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',18); FS=ImageFont.truetype('/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',15)
COL={'brow':(235,90,70),'sill':(90,150,240),'glass':(250,170,60),'frame':(150,150,150)}
def panel(root, title, sub):
    VS=load(root); p=VS.slit(0.14,0.045)  # a V16_37 gallery slit
    W,H=420,460; im=Image.new('RGB',(W,H),(22,22,26)); d=ImageDraw.Draw(im)
    S=2600; ox, oy = 120, 250
    # side section: horizontal = out of the hull (local z), vertical = up the hull (local x, the frame's up)
    d.line([(ox,40),(ox,H-40)],fill=(90,90,90),width=3); d.text((ox-100,H-34),'hull wall',fill=(150,150,150),font=FS)
    for c in p.comps:
        k=next((k for k in COL if c['name'].startswith(k)),None)
        if k is None: continue
        pts=[(ox+v.z*S, oy-v.x*S) for v in c['verts']]
        xs=[q[0] for q in pts]; ys=[q[1] for q in pts]
        d.rectangle([min(xs),min(ys),max(xs),max(ys)],outline=COL[k],fill=tuple(int(x*0.45) for x in COL[k]),width=2)
    d.text((10,8),title,fill=(235,235,235),font=F); d.text((10,32),sub,fill=(200,200,200),font=FS)
    d.text((W-130,H-90),'up the hull',fill=(200,200,200),font=FS); d.line([(W-40,H-60),(W-40,H-110)],fill=(200,200,200),width=2); d.polygon([(W-46,H-104),(W-34,H-104),(W-40,H-114)],fill=(200,200,200))
    return im
a=panel(sys.argv[1],'BEFORE (main 05f0ebc2)','brow hangs under the glass')
b=panel(sys.argv[2],'AFTER (opus/issue-2429)','brow over the glass, sill under it')
im=Image.new('RGB',(a.width*2+10,a.height+70),(22,22,26)); im.paste(a,(0,70)); im.paste(b,(a.width+10,70)); d=ImageDraw.Draw(im)
d.text((10,8),'V16_37 gallery window (kit slit 0.14 x 0.045), side section from the real kit geometry | kit stage, not in game',fill=(235,235,235),font=FS)
x=10
for k,lab in (('brow','brow hood'),('glass','lit glass'),('sill','sill'),('frame','frame')):
    d.rectangle([x,38,x+16,54],fill=COL[k]); d.text((x+22,37),lab,fill=(220,220,220),font=FS); x+=150
im.save(sys.argv[3],quality=92); print(im.size)
