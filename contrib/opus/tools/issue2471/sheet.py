from PIL import Image, ImageDraw, ImageFont
f=ImageFont.truetype('/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf',22); fs=ImageFont.truetype('/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',16)
def sheet(sc,title,cx,cy):
    W,H=700,400
    out=Image.new('RGB',(W*2+30,H+90),(12,14,20)); d=ImageDraw.Draw(out)
    d.text((14,10),title,font=f,fill=(235,235,235))
    for i,(m,lab) in enumerate([('before','BEFORE (main 0fdc4abc): every hull 1.6x class length'),('after','AFTER (issue 2471): size law + rest pose')]):
        im=Image.open(f'{sc}_{m}.png').convert('RGB').crop((cx-W//2,cy-H//2,cx+W//2,cy+H//2))
        x=10+i*(W+10); out.paste(im,(x,44)); d.text((x+6,50),lab,font=fs,fill=(255,200,120))
    d.text((14,H+54),'Code name SIZE2471-%s. Camera 170, true pixels, cloud render (Forward+ on lavapipe, plain lights, no board effects). Stage: code built, not yet in the installed game.'%sc.upper(),font=fs,fill=(170,180,195))
    out.save(f'SIZE2471_{sc}.png')
sheet('station','Sunward fleet of 6 around a station hex (red): dreadnought, battleship, cruiser, carrier, destroyer, frigate',960,560)
sheet('capitals','Two capitals on neighbouring hexes, head on: Directorate super-dreadnought and Sunward dreadnought',960,560)
