"""S2 layout before the shared fit scale. Blender X is length, Y is port, Z is up."""
import math
from contextlib import contextmanager

from mathutils import Matrix, Vector

PORTALS = (-34, -17, 0, 17, 34)
SIDE = 16
SOLE = -8
ROOF = 22
DECK = -2.3
CRANE = -5.5
NEAR = -1


class Yard:
    def __init__(self, parts, wreck):
        self.p = parts
        self.wreck = wreck
        self.anchors = []
        self.motion = {}

    @contextmanager
    def local(self, pos, axis='Z', angle=0):
        old = self.p.matrix
        self.p.matrix = old @ Matrix.Translation(Vector(pos)) @ Matrix.Rotation(angle, 4, axis)
        try:
            yield
        finally:
            self.p.matrix = old

    def group(self, name, kind, purpose, inside='frames, backing plates and service space'):
        self.p.record(name, kind, purpose, inside)
        self.p.rows[-1]['kit'] = 'neutral_shipyard'

    def mark(self, name, point, kind, **extra):
        self.anchors.append(dict(name=name, point=tuple(self.p.matrix @ Vector(point)),
                                 kind=kind, module=self.p.group, **extra))

    def brace(self, a, b, width, zone='frame'):
        a, b = Vector(a), Vector(b)
        direction = b - a
        old = self.p.matrix
        self.p.matrix = old @ Matrix.Translation((a + b) * .5) @ direction.to_track_quat('X', 'Z').to_matrix().to_4x4()
        self.p.box((0, 0, 0), (direction.length, width, width), zone)
        self.p.matrix = old

    def conduit(self, points, radius=.14, zone='pipe'):
        """A routed service line with collars at direction changes, not painted stripes."""
        points = list(map(Vector, points))
        for a,b in zip(points, points[1:]):
            self.p.rod(a,b,radius,zone,n=8)
        for p,q in zip(points[1:-1], points[2:]):
            axis = (q-p).normalized()
            self.p.rod(p-axis*.10,p+axis*.24,radius*1.46,'edge',n=8)

    def fastener(self, x, y, z, r=.082):
        self.p.rod((x, y, z-.04), (x, y, z+.035), r, 'edge', n=6)

    def plate(self, pos, length, width, thick=.17, zone='plate', pairs=4):
        x, y, z = pos
        self.p.box(pos, (length, width, thick), zone)
        top = z + thick * .5
        for i in range(pairs):
            xx = x + (i / max(1, pairs-1) - .5) * length * .84
            for side in (-1, 1):
                self.fastener(xx, y + side * width * .38, top)
        # Segmented weld beads hug the two ends of the lap instead of striping the plate.
        step = min(.21, width * .19)
        for end in (-1, 1):
            xx = x + end * (length * .5 - .035)
            for i in range(5):
                yy = y + (i-2) * step
                self.p.rod((xx-.045, yy-step*.43, top-.018),
                           (xx+.035, yy+step*.43, top-.012), .035, 'weld', n=6)

    def access_skin(self, pos, length, width, zone='plate2'):
        """A segmented removable skin set on a darker folded support tray."""
        x,y,z = pos
        self.p.box((x,y,z-.09),(length,width,.18),'frame')
        pitch = (length-.22)/3
        for i in (-1,0,1):
            self.plate((x+i*pitch,y,z+.084),pitch-.09,width-.23,.17,zone, pairs=2)
        for side in (-1,1):
            self.p.box((x,y+side*(width*.5-.052),z+.045),(length,.09,.12),'edge')

    def node_plate(self, t, basis, corners):
        """Each cell intersection has bolted end shoes on the actual four chords."""
        for c in corners:
            # Mount to the two outward faces. Upright and sloped members use
            # exactly the same local X axis as transverse ones.
            local = basis.transposed() @ c
            for j in (1,2):
                normal = Vector((0,0,0))
                normal[j] = math.copysign(1, local[j])
                offset = basis @ (normal*.31)
                old = self.p.matrix
                twist = Matrix.Rotation(-normal.y*math.pi/2 if j==1 else (0 if normal.z>0 else math.pi),4,'X')
                self.p.matrix = old @ Matrix.Translation(t+c+offset) @ basis.to_4x4() @ twist
                self.p.box((0,0,0),(.93,.69,.13),'plate2')
                for x in (-.29,.29):
                    for y in (-.19,.19):
                        self.fastener(x,y,.065,.065)
                self.p.matrix = old

    def tube_end(self, start, end, offsets, width):
        """Hollow chord with four jagged lips and dark inner faces."""
        a, b = Vector(start), Vector(end)
        axis = (b-a).normalized()
        basis = axis.to_track_quat('X', 'Z').to_matrix()
        outline = [(-1,-1), (1,-1), (1,1), (-1,1)]
        verts = []
        depth = min(1.05,(b-a).length*.70)
        for center, factor, shape in [(a, 1, (0,)*4), (b, 1, offsets),
                                      (b, .64, offsets), (b-axis*depth, .64, (0,)*4)]:
            verts.extend(center + basis @ Vector((dx, y*factor*width/2, z*factor*width/2))
                         for ((y, z), dx) in zip(outline, shape))
        for i in range(4):
            j = (i+1)%4
            self.p.mesh('ruptured_chord', verts, [(i,j,j+4,i+4)], 'scorch')
            self.p.mesh('bare_lip', verts, [(i+4,j+4,j+8,i+8)], 'bare_metal')
            self.p.mesh('dark_wall', verts, [(i+8,j+8,j+12,i+12)], 'recess', True)
        self.p.mesh('closed_depth', verts, [(12,13,14,15)], 'recess', True)
        self.p.mesh('chord_root', verts, [(3,2,1,0)], 'frame')
        return verts[4]

    def lattice(self, a, b, cells, spread=1.55, shear=False, anchor=None, burnt=False):
        a, b = Vector(a), Vector(b)
        axis = (b - a).normalized()
        basis = axis.to_track_quat('X', 'Z').to_matrix()
        corners = [basis @ Vector((0,y*spread/2,z*spread/2))
                   for y,z in ((-1,-1),(1,-1),(1,1),(-1,1))]
        with self.p.detail('lattice', 'four steel chords with cross braces, bolted shoes and segmented outer skins'):
            for i, c in enumerate(corners):
                start = a+c
                end = b+c
                if shear:
                    cut = end-axis*(.22*i)
                    burn = cut.lerp(start,.30)
                    self.brace(start,burn,.57,'heated_steel' if burnt else 'frame')
                    lip = self.tube_end(burn, cut, (.11,-.24,.32,-.04), .57)
                    if i==0 and anchor:
                        self.mark(anchor,lip,'damage')
                else:
                    self.brace(start-.20*axis,end+.20*axis,.57,'heated_steel' if burnt else 'frame')
            for step in range(cells+1):
                t = a.lerp(b, step/cells)
                if shear and step == cells:
                    break
                last = a.lerp(b, (step-1)/cells)
                for i, c in enumerate(corners):
                    nxt = corners[(i+1)%4]
                    if i in (0, 2) or step % 2 == 0:
                        self.brace(t+c, t+nxt, .30, 'edge')
                    if step > 0:
                        self.brace(last+(c if step%2 else nxt), t+(nxt if step%2 else c), .28,
                                   'heated_steel' if burnt else 'trim')
                self.node_plate(t,basis,corners)
                if step > 0:
                    # Alternating low armour strips leave the diagonal web open.
                    old = self.p.matrix
                    for c in (corners[1],corners[3]):
                        self.p.matrix = old @ Matrix.Translation((last+t)*.5+c) @ basis.to_4x4()
                        self.p.box((0,0,.30),((t-last).length-.99,.41,.13), 'heated_steel' if burnt else 'plate')
                    self.p.matrix = old

    def gantry(self):
        for i, x in enumerate(PORTALS):
            for side in (-1, 1):
                self.group(f'post_{i}_{side:+d}', 'portal_post', 'welded portal leg and keyed deck shoe')
                y = SIDE*side
                self.plate((x,y,SOLE), 3.2, 3, .46, 'plate2', 3)
                shorter = self.wreck and i == 2 and side == NEAR
                if shorter:
                    knee = (-.55,y+.68,-1.6)
                    self.lattice((x,y,SOLE+.2),knee,2,burnt=True)
                    self.lattice(knee,(-3.4,y+3.9,5.4),2,shear=True,burnt=True)
                else:
                    self.lattice((x,y,SOLE+.2), (x,y,ROOF), 5)
                for z in ((-6.8,) if shorter else (-6.8, 0.0, 7.4, 14.9)):
                    with self.local((x,y+side*1.05,z), 'X', -side*math.pi/2):
                        self.access_skin((0,0,0), 1.9, .64)
                if not shorter:
                    for dx in (-.48,-.16):
                        self.conduit([(x+dx,y-side*.50,SOLE+.40),(x+dx,y-side*1.24,SOLE+1.4),
                                      (x+dx,y-side*1.24,ROOF-1.8),(x+.65,y-side*1.24,ROOF-.92)], .108)
            self.group(f'portal_{i}', 'cross_truss', 'transverse upper roof frame')
            cut = self.wreck and i == 2
            if cut:
                knee = (1.1,1.8,ROOF-2.7)
                self.lattice((x,SIDE,ROOF),knee,3,burnt=True)
                self.lattice(knee,(-2.3,-7.0,ROOF-11.6),3,shear=True,
                             anchor='anchor_shear_portal',burnt=True)
            else:
                self.lattice((x,-SIDE,ROOF), (x,SIDE,ROOF), 6)
        for side in (-1, 1):
            y = SIDE*side
            for i, (a,b) in enumerate(zip(PORTALS, PORTALS[1:])):
                self.group(f'sole_{i}_{side:+d}', 'lower_truss', 'lower rail with integral cable tray')
                self.lattice((a,y,SOLE),(b,y,SOLE), 4)
                for dy,dz in ((1.28,.13),(1.65,.46),(1.36,.77)):
                    self.conduit([(a,y-side*.79,SOLE+dz),(a+1.0,y-side*dy,SOLE+dz),
                                  (b-1.0,y-side*dy,SOLE+dz),(b,y-side*.79,SOLE+dz)],.105)
                broken = self.wreck and side == NEAR and i in (1,2)
                self.group(f'rail_{i}_{side:+d}', 'sheared_bay' if broken else 'rail', 'top chord and trolley roller track')
                if broken:
                    start = a if i == 1 else b
                    end = (a+5.8,y+1.6,ROOF-5.3) if i == 1 else (b-5.1,y+2.6,ROOF-3.5)
                    self.lattice((start,y,ROOF),end,2,shear=True,burnt=True,
                                 anchor='anchor_shear_rail' if i==1 else None)
                    with self.local((end[0],end[1],end[2]+.45), 'Y', .48 if i==1 else 2.65):
                        self.p.torn_plate(2.6, 1.44, .21, 'heated_steel', fold=-.24)
                else:
                    left = (a,y,ROOF)
                    right = (b,y,ROOF)
                    self.lattice(left, right, 4)
                    # Continuous machined running surface, with real keeper blocks and conduit below it.
                    self.brace((a,y,ROOF+1.02),(b,y,ROOF+1.02),.49,'edge')
                    for x in (a+1.4,a+5.9,b-5.9,b-1.4):
                        self.plate((x,y,ROOF+.78),1.20,1.03,.22,'plate2',pairs=2)
                for x in (a+3.5, b-3.5):
                    self.p.box((x,y,SOLE-1.02), (2.8,3,.42), 'recess')
        for i, x in enumerate((-21, 3, 23)):
            self.group(f'roof_cover_{i}', 'roof_cover', 'segmented removable roof cross covers')
            # Leave the upper cross-braces visible outside the covered service strips.
            for y in (-10, -5, 0, 5, 10):
                cut = self.wreck and i == 1
                if cut and y <= 0:
                    continue
                joint = PORTALS[i+1] if i != 2 else PORTALS[3]
                drop = max(0,(16-y)/14.2)*2.7 if cut else 0
                self.brace((joint,y,ROOF+.72-drop), (x+2.8,y,ROOF+1.23-drop), .38, 'edge')
                self.access_skin((x,y,ROOF+1.38-drop), 5.7, 4.7)

    def torn_deck_tile(self, x, y, length, width, angle):
        # Starting from the seam between removable tiles, tear both the top and
        # the backing skin. The concave lip cuts inward and curls in height.
        profile = ((-.50,-.50,0),(.50,-.50,0),(.23,-.32,.29),(.38,-.16,.54),
                   (-.21,-.02,.16),(.15,.10,-.18),(.02,.27,-.37),(.49,.50,.08),(-.50,.50,0))
        with self.local((x,y,DECK+.15),'Z',angle):
            top = [(u*length,v*width,z) for u,v,z in profile]
            n = len(top)
            points = [*top,*((u,v,z-.31) for u,v,z in top)]
            self.p.mesh('burnt_skin',top,[tuple(range(n))],'scorch')
            self.p.mesh('liner',points,[tuple(reversed(range(n,2*n)))],'recess',True)
            for i in range(n):
                j = (i+1)%n
                self.p.mesh('torn_deck_edge',points,[(i,i+n,j+n,j)],'bare_metal' if 1<=i<7 else 'deck')
            # The same welded-root torn sheet fitting used on wrecked station and
            # yard parts, with its support ribs on the exposed underside.
            with self.local((-.47*length,-.33*width,-.22),'Y',.10):
                self.p.torn_plate(length*.68,width*.46,.14,'heated_steel',fold=-.42)

    def cradle(self):
        self.group('work_deck', 'deck', 'layered workshop deck and cross members', 'cross beams and paired trunk runs')
        for x in (-24, -17, -8.5, 0, 8.5, 17, 24):
            self.brace((x,-6.7,DECK-.93), (x,-SIDE,SOLE), .72, 'frame')
            self.brace((x,6.7,DECK-.93), (x,SIDE,SOLE), .72, 'frame')
            self.brace((x,-6.7,DECK-1.32),(x,6.7,DECK-1.32),.47,'edge')
            for s in (-1,1):
                self.p.box((x,s*SIDE,SOLE),(.81,2.33,1.92),'edge')
        for y in (-6.46,6.46):
            runs = ((-25.4,-8.50),(0,25.4)) if self.wreck and y<0 else ((-25.4,25.4),)
            for a,b in runs:
                self.brace((a,y,DECK+.23),(b,y,DECK+.23),.17,'trim')
                for offset in (-.21,.20):
                    self.conduit([(a,y+offset,DECK-.67),(a+.5,y+offset,DECK-.95),
                                  (b-.5,y+offset,DECK-.95),(b,y+offset,DECK-.71)],.135)
                for x in range(-21,22,7):
                    if a+.9 < x < b-.9:
                        self.p.box((x,y,DECK+.35),(.69,.29,.09),'oxide')
                        self.fastener(x,y,DECK+.397)
        for y in (-3.3,0,3.3):
            self.brace((-25.4,y,DECK-.63),(25.4,y,DECK-.63),.27,'frame')
        self.group('deck_skin', 'deck_skin', 'individually mounted inspection covers, seams and bolt rows')
        torn = {(3,0):0, (6,0):math.pi, (4,1):-math.pi/2, (5,1):-math.pi/2}
        for i in range(12):
            x = (i-5.5)*4.25
            for j in range(4):
                y = (j-1.5)*3.3
                if self.wreck and (i,j) in ((4,0),(5,0)):
                    continue
                if self.wreck and (i,j) in torn:
                    self.p.group = 'deck_fracture'
                    angle = torn[i,j]
                    l,w = (3.18,4.11) if j else (4.11,3.18)
                    self.torn_deck_tile(x,y,l,w,angle)
                    self.p.group = 'deck_skin'
                    continue
                self.p.box((x,y,DECK-.26),(4.14,3.18,.53),'frame',True)
                self.access_skin((x,y,DECK+.064),4.13,3.15,'deck' if (i+j)%4 else 'trim')
        if self.wreck:
            self.group('deck_fracture','torn_deck','jagged seams through plate and liner expose stacked ribs and broken supply lines',
                       'cutaway ladder frame, ribs and conduits')
            with self.p.detail('open_deck_ribs','charred underdeck and open ended trunk drops'):
                for x in (-7.3,-5.4,-2.8,-1.05):
                    self.brace((x,-6.55,DECK-.54),(x+.33,-3.25,DECK-.76),.31,'heated_steel')
                    self.brace((x,-3.42,DECK-.77),(x+.08,-5.9,DECK-1.46),.19,'edge')
                for i in range(3):
                    self.conduit([(-8.55,-6.53+i*.28,DECK-.63),(-6.4,-6.4+i*.43,DECK-.94),
                                  (-5.06+i*.30,-6.10+i*.62,DECK-1.38-i*.15)],.115,'scorch')
        for x in (-11.8, 11.8):
            for s in (-1,1):
                y=s*4.55
                self.group(f'clamp_{x:+g}_{s:+d}', 'clamp', 'anchored hydraulic jaw seats the unfinished hull')
                self.plate((x,y,DECK+.25), 2.85,2.6,.31, 'trim', 4)
                self.p.box((x,y,DECK+1.13), (2.1,1.4,1.5), 'edge')
                for dx in (-.60,.60):
                    a,b = Vector((x+dx,y,DECK+.74)),Vector((x+dx,s*3.48,1.45))
                    self.p.rod(a,a.lerp(b,.68),.28,'frame',n=12)
                    self.p.rod(a.lerp(b,.65),a.lerp(b,.74),.33,'edge',n=12)
                    self.p.rod(a.lerp(b,.70),b,.16,'bare_metal',n=10)
                self.p.box((x,s*3.55,1.15), (1.7,1.45,.67), 'frame')
                self.p.box((x,s*3.21,1.81), (1.52,.58,.79), 'edge')
                for j in range(5):
                    self.p.box((x+(j-2)*.28,s*3.02,1.99),(.16,.34,.36),'trim')
                self.conduit([(x-.8,y,DECK+.66),(x-1.10,y,DECK+1.12),
                              (x-1.10,s*4.45,DECK+1.81),(x-.8,s*4.22,DECK+1.9)],.09)
                self.mark(f'anchor_clamp_{x:+g}_{s:+d}', (x,y,DECK+1.88), 'clamp')

    def frame(self):
        self.group('partial_frame', 'unfinished_hull', 'civilian keel, incomplete plates and open pressure ribs',
                   'visible deck between tapered hoops and long stringers')
        rings = [(-20,1.0,1.65),(-16,2.4,2.9),(-11.8,3.1,3.45),(-4,3.6,4.3),
                 (4,3.58,4.25),(11.8,3.05,3.45),(16,2.35,2.7),(20,1.30,2.25)]
        hoops = []
        for x,w,h in rings:
            points = [Vector((x,y*w, .87+z*h)) for y,z in
                      ((-.53,0),(.53,0),(1,.30),(1,.69),(.57,1),(-.57,1),(-1,.69),(-1,.30))]
            hoops.append(points)
            for a,b in zip(points, points[1:]+points[:1]):
                self.brace(a,b,.30,'frame')
            self.brace((x,-w,.87+h*.42), (x,w,.87+h*.42), .23, 'edge')
        for i,(a,b) in enumerate(zip(hoops,hoops[1:])):
            for j in (0,1,2,3,4,5,6,7):
                self.brace(a[j],b[j],.19,'trim')
            x,w,h = rings[i]
            nx,nw,nh = rings[i+1]
            self.plate(((x+nx)/2,0,.91), nx-x, min(w,nw)*1.03, .29,'deck',3)
            for j in ([1,2,3,4,5,6] if i < 2 else [6,7] if i < 5 else [1,2,7]):
                k=(j+1)%8
                top=[a[j],a[k],b[k],b[j]]
                normal=(top[1]-top[0]).cross(top[3]-top[0]).normalized()
                center=sum(top,Vector())/4
                top=[v.lerp(center,.045)+normal*.19 for v in top]
                self.p.mesh('installed_skin', [*top, *(v-normal*.22 for v in top)],
                            [(0,1,2,3),(4,7,6,5),(0,4,5,1),(1,5,6,2),(2,6,7,3),(3,7,4,0)],
                            'plate2' if (i+j)%3==1 else 'plate')
                for t in (.12,.34,.66,.88):
                    for v in (top[0].lerp(top[3],t), top[1].lerp(top[2],t)):
                        self.p.rod(v-normal*.045,v+normal*.062,.072,'edge',n=6)
        with self.local((-19.5,0,.95)):
            self.p.pipe_pair(39,.48)
        self.mark('anchor_frame_keel', (0,0,1.055), 'service')

    def tower(self, side):
        x,y=side*37.3,-SIDE
        self.group('tower_west' if side<0 else 'tower_east','control_tower',
                   'end control room with mullioned windows, deck, and pressure access')
        for dz,w,d,h in [(-4.35,3.8,4.5,7.3),(6.45,3.05,3.68,15),(16.4,4.08,4.55,4.75),
                         (20.85,5.03,5.30,4.25),(23.13,4.74,4.95,.44)]:
            self.p.box((x,y,dz),(w,d,h),'plate')
        for z in (-5,0,5,10,15):
            self.p.box((x,y,z),(3.45,4.03,.31),'trim')
        for yy in (-1.32,1.32):
            self.brace((x,y+yy,SOLE), (side*34,y+yy,SOLE+.15), .64,'edge')
            self.brace((x,y+yy,ROOF), (side*34,y+yy,ROOF), .60,'edge')
            self.brace((x,y+yy,-4.7), (side*34,y+yy,4.15), .46)
        for k in range(4):
            with self.local((x,y+(k-1.5)*.91,6.15),'Y',side*math.pi/2):
                self.plate((0,0,0), 11.9,.78,.21,'plate2',6)
        with self.local((x,y+2.01,10.95),'X',-math.pi/2):
            self.p.airlock(1.04)
        for face in (-1,1):
            with self.local((x,y+face*2.66,20.98),'X',-face*math.pi/2):
                self.p.box((0,0,0),(4.56,1.40,.22),'edge')
                self.p.box((0,0,.12),(4.37,1.11,.12),'recess')
                for pane in range(7):
                    px=(pane-3)*.604
                    self.p.box((px,0,.188),(.53,.93,.03),
                               'glass_dark' if self.wreck or pane in (1,5) else 'glass_warm')
                self.p.box((0,-.63,.26),(4.63,.17,.34),'trim')
                self.p.box((0,.63,.25),(4.63,.16,.40),'trim')
        self.p.rod((x-1.55,y,23.3),(x-1.55,y,25.3),.075,'trim')
        self.p.rod((x-1.92,y,24.77),(x-1.18,y,24.77),.064,'edge')
        self.lamp('red_w' if side < 0 else 'red_e', (x+.7,y,23.35), 'red',
                  'dark' if self.wreck and side<0 else 'flicker' if self.wreck else 'blink')

    def service(self):
        y=SIDE+1.8
        self.group('service_module','service_module','outer side pressure modules and supply catwalk')
        self.brace((-18.5,SIDE,4.25),(18.5,SIDE,4.25),1.1,'edge')
        for x in (-17,0,17):
            self.p.box((x,SIDE,4.25),(2.4,2.35,1.7),'frame')
        for x in (-15.4,-7.7,0,7.7,15.4):
            self.p.box((x,y,8.25),(7.48,3.2,3.25),'plate')
            self.access_skin((x,y,10),7.35,3.45)
            self.p.box((x,y,6.56),(7.62,3.7,.38),'edge')
            self.brace((x,y,6.55),(x,SIDE,4.25),.65)
            with self.local((x+1.0,y+1.6,8.0),'X',-math.pi/2):
                self.p.airlock(.89)
            self.p.box((x-1.4,y+1.62,8.23),(2.3,.12,1.3),'recess')
            for i in range(9):
                self.p.box((x-2.32+i*.23,y+1.77,8.23),(.105,.3,1.17),'frame')
            self.plate((x,y+2,6.4),7.48,1.59,.22,'deck')
            with self.local((x-3.74,y+2.14,6.52)):
                self.p.handrail(7.48,.9)
        with self.local((-19,y-.9,10.22)):
            self.p.pipe_pair(38,.45)

    def catwalks(self):
        for side in (-1,1):
            for i,(a,b) in enumerate(((-17,-6),(4,16))):
                name = f'catwalk_{i}_{side:+d}'
                self.group(name,'maintenance_gantry','grated outboard work deck, pipe race and tether rails')
                y,z = side*8.1,DECK-.27
                if self.wreck and side==NEAR and i==0:
                    b = -9.5
                for edge in (-1,1):
                    self.brace((a,y+edge*.73,z-.12),(b,y+edge*.73,z-.12),.18,'edge')
                for step in range(int((b-a)/.21)+1):
                    self.p.box((a+step*.21,y,z),(.145,1.46,.12),'deck')
                for x in (a+.75,b-.65):
                    self.brace((x,y-side*.92,z-.12),(x,y+side*.82,z-.12),.31,'frame')
                    self.brace((x,y+side*.62,z-.24),(x,side*12.2,SOLE+2.3),.36,'frame')
                    self.plate((x,y,z+.09),.65,1.47,.14,'plate2',pairs=2)
                with self.local((a,y,z+.05)):
                    self.p.handrail(b-a,1.35)
                self.conduit([(a,y,z-.45),(a+.36,y+side*.49,z-.49),
                              (b-.39,y+side*.49,z-.49),(b,y,z-.43)],.136)
                for k,ink in enumerate(('task','amber')):
                    x = a+.64 if k==0 else b-.65
                    self.p.box((x,y+side*.69,z+.27),(.29,.23,.58),'frame')
                    self.lamp(f'catwalk_{i}_{side:+d}_{k}',(x,y+side*.69,z+.63),ink,
                              'dark' if self.wreck else 'steady', (x,y-side*.45,z+.16), .22)
                if i == (0 if side < 0 else 1):
                    x = a+2.05
                    self.group(f'jib_{side:+d}','bay_jib','bolted maintenance crane on the outboard catwalk')
                    self.plate((x,y,z+.16),1.7,1.55,.24,'trim',pairs=3)
                    self.p.rod((x,y,z+.19),(x,y,z+.86),.31,'frame',n=12)
                    self.conduit([(x+.63,y,z+.18),(x+.50,y,z+.48),(x+.33,y,z+.65)],.093)
                    with self.local((x,y,z+.75),'Z',-side*math.pi*.34):
                        self.p.crane(3.65)

    def lamp(self, name, pos, ink, mode, target=None, size=None):
        socket = self.p.group
        with self.local(pos):
            direction = Vector((0,0,1)) if target is None else (Vector(target)-Vector(pos)).normalized()
            old = self.p.matrix
            self.p.matrix = old @ direction.to_track_quat('Z', 'Y').to_matrix().to_4x4()
            scale = size if size is not None else (.57 if target else .33)
            self.p.box((0,0,-.25),(scale*2.8,scale*2.2,.60),'edge')
            self.p.box((0,0,.026),(scale*2.32,scale*1.79,.13),'recess')
            self.mark('anchor_lamp_'+name,(0,0,.09),'lamp', state=mode, ink=ink, aim=tuple(direction))
            self.group('lens_'+name, 'lens', 'recessed lens seated in '+socket)
            zone = 'glass_dark' if mode=='dark' else 'lamp_'+ink
            self.p.box((0,0,.106),(scale*2.10,scale*1.61,.045),zone)
            self.motion[self.p.group] = dict(type='lens', pivot=tuple(self.p.matrix @ Vector((0,0,.106))), state=mode)
            self.p.matrix = old
        self.p.group = socket

    def crane(self):
        self.group('crane_bridge','crane','rail trolley with bogies, bridge, guide track and winch')
        x = CRANE
        for side in (-1,1):
            y=side*SIDE
            if self.wreck and side == NEAR:
                continue
            self.p.box((x,y,ROOF+1.89),(4.15,2.8,.93),'frame')
            for xx in (x-1.42,x+1.42):
                self.p.rod((xx,y-.53,ROOF+1.67),(xx,y+.53,ROOF+1.67),.41,'edge', n=14)
                self.p.rod((xx,y-.69,ROOF+1.67),(xx,y-.53,ROOF+1.67),.26,'bare_metal',n=12)
            self.access_skin((x,y,ROOF+2.45),3.94,2.80)
        self.lattice((x,SIDE,ROOF+2.33),(x,1.2 if self.wreck else -SIDE,ROOF+2.33),
                     4 if self.wreck else 8, 1.68,burnt=self.wreck)
        self.p.box((x,0,ROOF+.94), (2.17,2.9,1.25),'recess')
        self.p.rod((x-1.13,0,ROOF+.94),(x+1.13,0,ROOF+.94),.69,'trim',n=16)
        for dx in (-.76,-.49,-.22,.06,.33,.60):
            self.p.rod((x+dx-.045,0,ROOF+.94),(x+dx+.045,0,ROOF+.94),.73,'edge',n=16)
        for dy in (-.55,.55):
            bottom=8.6 if not self.wreck else 12.15+dy
            self.p.rod((x,dy,ROOF+.62),(x+(.8 if self.wreck else .0),dy,bottom),.084,'edge',6)
        self.mark('anchor_winch',(x,0,ROOF+1.645),'hoist')
        if self.wreck:
            self.group('crane_fold','folded_crane','outboard trolley wing twisted down at the winch hinge')
            knee = (x-2.0,-3.8,18.2)
            self.lattice((x,1.2,ROOF+2.33),knee,2,1.68,burnt=True)
            self.lattice(knee,(x+2.7,-9.5,7.0),3,1.68,True,'anchor_fold',True)
            with self.local((x-.95,-3.65,18.5),'Y',.54):
                self.p.torn_plate(3.9,1.65,.21,'heated_steel',fold=-.28)
        else:
            self.group('rigged_plate','lifted_panel','winch spreader and slung plate over exposed hull hoops')
            self.p.box((x,0,8.59),(1.16,1.96,.30),'trim')
            for sx in (-1,1):
                for sy in (-1,1):
                    self.p.rod((x+sx*.46,sy*.77,8.52),(x+sx*2.4,sy*1.94,7.36),.075,'edge',6)
            self.plate((x,0,7.16),5.42,4.48,.31,'plate2',5)
            self.mark('anchor_lift',(x,0,7.315),'hoist')

    def lamps(self):
        for x in (-29.3,29.3):
            for s in (-1,1):
                self.group(f'flood_mount_{x:+g}_{s:+d}', 'light_fixture', 'top corner lamp aimed down toward the cradle')
                y=s*SIDE
                self.brace((x,y,ROOF-.37),(x,y-s*1.05,ROOF-.69),.33,'edge')
                self.lamp(f'flood_{x:+g}_{s:+d}',(x,y-s*1.33,ROOF-.83),
                          'work','dark' if self.wreck else 'steady',(x*.35,0,2.9))
        for i,x in enumerate((-34,0,34)):
            self.group(f'amber_mount_{i}','light_fixture','amber safety beacon on each of three portal crowns')
            pos = (x,0,ROOF+.76) if not self.wreck or i!=1 else (1.1,1.8,ROOF-1.94)
            self.lamp(f'amber_{i}',pos,'amber','dark' if self.wreck else 'blink')

    def fallen_truss(self):
        self.group('fallen_truss','buckled_span','broken rail section lodged across the torn approach deck')
        impact,knee = (-7.5,-7.3,DECK+.95),(-3.7,-11.1,1.1)
        self.lattice(impact,knee,2,burnt=True)
        self.lattice(knee,(3.4,-13.5,6.9),3,1.55,shear=True,burnt=True)
        self.lattice((-6.35,-8.5,DECK+.72),(-11.4,-11.4,3.45),2,1.26,shear=True,burnt=True)
        with self.local((-6.3,-6.2,DECK+.13),'Y',-.45):
            self.p.torn_plate(4.25,2.46,.24,'scorch',fold=.37)

    def scraps(self):
        for i,(x,y,z) in enumerate([(-11.7,-12.7,14.8),(-7.3,-13.3,15.4),(-1.9,-15.1,9.4),
                                     (-7.6,-10.5,8.1),(-3.4,-9.1,2.8),(5.5,-14.7,8.7)]):
            name = f'debris_{i}'
            self.group(name,'drifting_debris','cold thick torn skin from the sheared bay')
            with self.local((x,y,z),'Y',i*.82+.16):
                self.p.torn_plate(1.9-i*.09,1.33-i*.08,.15,'heated_steel' if i%2 else 'edge',fold=.38)
            self.motion[name] = dict(type='drift', pivot=tuple(self.p.matrix @ Vector((x,y,z))), phase=i)

    def build(self):
        self.gantry()
        self.cradle()
        self.frame()
        for side in (-1,1):
            self.tower(side)
        self.service()
        self.catwalks()
        self.crane()
        self.lamps()
        if self.wreck:
            self.fallen_truss()
            self.scraps()
