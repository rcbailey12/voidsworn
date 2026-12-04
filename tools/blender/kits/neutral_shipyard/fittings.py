"""Visible working fittings on the S2 frame, using the neutral kit parts."""
import math


def race(yard, a, b, side, roof):
    """Pair of heavy supply lines on cross-saddles under the trolley track."""
    p = yard.p
    with p.detail('upper_race', 'service supply and return with flanged unions and bolted cross-saddles'):
        for x in (a+.55, (a+b)/2, b-.55):
            p.box((x,side*15.07,roof-.72),(.55,1.72,.29),'frame')
            p.box((x,side*14.44,roof-.54),(.42,1.26,.17),'edge')
            for y in (side*13.95,side*14.93):
                yard.fastener(x,y,roof-.45,.096)
        for i, (y, radius) in enumerate(((14.14,.21),(14.83,.30))):
            z = roof-.10 + .15*i
            yard.conduit([(a,side*15.3,z-.55),(a+.64,side*y,z),
                          (b-.64,side*y,z),(b,side*15.3,z-.55)], radius, 'plate2' if i else 'pipe')
            for x in (a+1.4,b-1.4):
                p.rod((x-.23,side*y,z),(x+.23,side*y,z),radius+.095,'edge',n=10)
        x = (a+b)/2
        p.box((x,side*14.47,roof-1.08),(1.62,1.44,.64),'edge')
        yard.plate((x,side*14.44,roof-.70),1.45,1.32,.16,'plate2',pairs=3)


def walkway(yard, a, b, y, z, sole):
    """Open tread run on a deep support channel with substantial tether rails."""
    p = yard.p
    side = math.copysign(1,y)
    with p.detail('work_walkway','open treads, runner, floor mounts, diagonal brackets and tether rail'):
        for sign in (-1,1):
            yy = y+sign*.93
            yard.brace((a,yy,z-.12),(b,yy,z-.12),.27,'edge')
        steps = math.ceil((b-a)/.46)
        for i in range(steps):
            x = a+(i+.5)*(b-a)/steps
            p.box((x,y,z),(.29,1.96,.14),'plate2' if i%5==0 else 'trim')
        for x in (a+.63,b-.63):
            yard.brace((x,y-side*1.75,z-.19),(x,y+side*1.02,z-.19),.36,'frame')
            yard.brace((x,y+side*.84,z-.33),(x,side*15.22,sole+.77),.43,'frame')
            yard.plate((x,y,z+.1),.83,2.06,.18,'plate',pairs=2)
        with yard.local((a,y,z+.04)):
            p.handrail(b-a,1.78)
        # Two continuous stout rails on the exposed side, not just painted lines.
        yy = y+side*.92
        for h in (.58,1.13):
            p.rod((a,yy,z+h),(b,yy,z+h),.088,'plate2',n=8)
        for i in range(5):
            x = a+i*(b-a)/4
            p.rod((x,yy,z),(x,yy,z+1.13),.10,'edge',n=8)
        yard.conduit([(a,y,z-.43),(a+.54,y+side*.59,z-.52),
                      (b-.54,y+side*.59,z-.52),(b,y,z-.43)],.18)


def jib(yard, x, y, z, side):
    """Workshop crane with a reinforced pivot, two chord rails and a grab."""
    p = yard.p
    with p.detail('reinforced_jib','wide crane neck, drive pod, relieved twin girders, reeved cable and grab'):
        yard.plate((x,y,z+.20),2.55,1.92,.30,'trim',pairs=4)
        p.rod((x,y,z+.28),(x,y,z+1.60),.42,'frame',n=14)
        for h in (.58,1.28):
            p.rod((x,y,z+h),(x,y,z+h+.27),.55,'edge',n=14)
        yard.conduit([(x+.89,y,z+.33),(x+.67,y,z+.72),(x+.50,y,z+1.5)],.14)
        angle = -side*(.64 if side<0 else 2.43)
        with yard.local((x,y,z+1.51),'Z',angle):
            p.crane(4.8)
            p.box((.34,0,1.30),(1.29,.96,.79),'frame')
            yard.plate((.34,0,1.72),1.4,1.0,.18,'plate2',pairs=3)
            for yy in (-.25,.25):
                yard.brace((.55,yy,1.52),(4.74,yy,1.52),.20,'plate2')
                yard.brace((.44,yy,1.04),(4.67,yy,1.40),.20,'edge')
                for i in range(4):
                    a = .68+i*.98
                    yard.brace((a,yy,1.07+i*.08),(a+.74,yy,1.50),.14,'trim')
                p.rod((4.65,yy*.53,1.48),(4.72,yy*.53,.43),.075,'pipe',n=8)
                yard.brace((4.72,yy*.53,.40),(4.72,yy,.14),.16,'edge')
            p.box((4.72,0,.42),(.56,.62,.30),'plate2')


def clamp_jaw(yard, x, y, deck, side):
    """Ribbed outer clamp cheeks and collar, alongside the existing piston pair."""
    p = yard.p
    with p.detail('docking_clamp','machined clamp jaw, ribbed piston guards, and a load-bearing shoe'):
        for dx in (-.78,.78):
            yard.brace((x+dx,y+side*.65,deck+.39),(x+dx,y+side*.08,deck+2.65),.43,'plate2')
            yard.brace((x+dx,y+side*.07,deck+2.65),(x+dx,side*3.56,1.89),.34,'frame')
            for j in range(3):
                h = deck+.63+j*.47
                p.box((x+dx,y+side*(.82-.12*j),h),(.56,.26,.19),'edge')
        p.box((x,side*3.58,1.63),(2.04,.57,.46),'plate2')
        for dx in (-.80,0,.80):
            yard.fastener(x+dx,side*3.72,1.86,.13)
