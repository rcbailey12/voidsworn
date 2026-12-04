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

    def tube_end(self, start, end, offsets, width):
        """Hollow chord with four jagged lips and dark inner faces."""
        a, b = Vector(start), Vector(end)
        axis = (b-a).normalized()
        basis = axis.to_track_quat('X', 'Z').to_matrix()
        outline = [(-1,-1), (1,-1), (1,1), (-1,1)]
        verts = []
        for center, factor, shape in [(a, 1, (0,)*4), (b, 1, offsets),
                                      (b, .64, offsets), (b-axis*1.05, .64, (0,)*4)]:
            verts.extend(center + basis @ Vector((dx, y*factor*width/2, z*factor*width/2))
                         for ((y, z), dx) in zip(outline, shape))
        for i in range(4):
            j = (i+1)%4
            self.p.mesh('ruptured_chord', verts, [(i,j,j+4,i+4)], 'frame')
            self.p.mesh('bare_lip', verts, [(i+4,j+4,j+8,i+8)], 'edge')
            self.p.mesh('dark_wall', verts, [(i+8,j+8,j+12,i+12)], 'recess', True)
        self.p.mesh('closed_depth', verts, [(12,13,14,15)], 'recess', True)
        return verts[4]

    def lattice(self, a, b, cells, spread=1.55, shear=False, anchor=None):
        a, b = Vector(a), Vector(b)
        axis = (b - a).normalized()
        basis = axis.to_track_quat('X', 'Z').to_matrix()
        corners = [basis @ Vector((0,y*spread/2,z*spread/2))
                   for y,z in ((-1,-1),(1,-1),(1,1),(-1,1))]
        with self.p.detail('lattice', 'four steel chords with cross bracing and fishplate joints'):
            for i, c in enumerate(corners):
                if shear:
                    cut = b+c-axis*(.22*i)
                    lip = self.tube_end(a+c, cut, (.11,-.24,.32,-.04), .57)
                    if i==0 and anchor:
                        self.mark(anchor,lip,'damage')
                else:
                    self.brace(a+c, b+c, .57)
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
                        self.brace(last+(c if step%2 else nxt), t+(nxt if step%2 else c), .28, 'trim')
                if abs(axis.z) < .1:
                    if abs(axis.x) > .9:
                        self.plate(t + Vector((0,0,spread/2+.29)), .82, spread+.68, pairs=2)
                    else:
                        with self.local(t + Vector((0,0,spread/2+.29)), 'Z', math.pi/2):
                            self.plate((0,0,0), .82, spread+.68, pairs=2)

    def gantry(self):
        for i, x in enumerate(PORTALS):
            for side in (-1, 1):
                self.group(f'post_{i}_{side:+d}', 'portal_post', 'welded portal leg and keyed deck shoe')
                y = SIDE*side
                self.plate((x,y,SOLE), 3.2, 3, .46, 'plate2', 3)
                shorter = self.wreck and i == 2 and side == 1
                self.lattice((x,y,SOLE+.2), (x,y,ROOF-4 if shorter else ROOF), 5, shear=shorter)
                for z in (-6.8, 0.0, 7.4, 14.9):
                    with self.local((x,y+side*1.05,z), 'X', -side*math.pi/2):
                        self.plate((0,0,0), 1.9, .64, .15, pairs=3)
            self.group(f'portal_{i}', 'cross_truss', 'transverse upper roof frame')
            cut = self.wreck and i == 2
            self.lattice((x,-SIDE,ROOF), (x,SIDE-5,ROOF-5.3) if cut else (x,SIDE,ROOF), 6,
                         shear=cut, anchor='anchor_shear_portal' if cut else None)
        for side in (-1, 1):
            y = SIDE*side
            for i, (a,b) in enumerate(zip(PORTALS, PORTALS[1:])):
                self.group(f'sole_{i}_{side:+d}', 'lower_truss', 'lower rail with integral cable tray')
                self.lattice((a,y,SOLE),(b,y,SOLE), 4)
                self.p.rod((a,y-side*.91,SOLE+.5), (b,y-side*.91,SOLE+.5), .11, 'trim')
                broken = self.wreck and side == 1 and i == 1
                self.group(f'rail_{i}_{side:+d}', 'sheared_bay' if broken else 'rail', 'top chord and trolley roller track')
                if broken:
                    self.lattice((a,y,ROOF), (a+4,y,ROOF-1.65), 2, shear=True, anchor='anchor_shear_rail')
                    self.lattice((b,y,ROOF-4), (b-2.8,y+.8,ROOF-3.2), 2, shear=True)
                    with self.local((a+2.7,y+.7,ROOF-1.6), 'Y', .38):
                        self.p.torn_plate(1.7, .75)
                else:
                    left = (a,y,ROOF-4) if self.wreck and side == 1 and i == 2 else (a,y,ROOF)
                    right = (b,y,ROOF)
                    self.lattice(left, right, 4)
                    self.brace(Vector(left)+Vector((0,0,1.02)), Vector(right)+Vector((0,0,1.02)), .49, 'edge')
                if not broken:
                    for x in (a+3.5, b-3.5):
                        self.p.box((x,y,SOLE-1.02), (2.8,3,.42), 'recess')
        for i, x in enumerate((-21, 3, 23)):
            self.group(f'roof_cover_{i}', 'roof_cover', 'segmented removable roof cross covers')
            # Leave the upper cross-braces visible outside the covered service strips.
            for y in (-10, -5, 0, 5, 10):
                cut = self.wreck and i == 1
                if cut and y >= 0:
                    continue
                joint = PORTALS[i+1] if i != 2 else PORTALS[3]
                self.brace((joint,y,ROOF+.72), (x+2.8,y,ROOF+1.23), .38, 'edge')
                self.plate((x,y,ROOF+1.38), 5.7, 4.7, .25, 'plate2', 4)

    def cradle(self):
        self.group('work_deck', 'deck', 'layered workshop deck and cross members', 'cross beams and paired trunk runs')
        self.p.box((0,0,DECK-.53), (51,13.4,1.14), 'recess', True)
        for x in (-24, -17, -8.5, 0, 8.5, 17, 24):
            self.brace((x,-6.7,DECK-.93), (x,-SIDE,SOLE), .72, 'frame')
            self.brace((x,6.7,DECK-.93), (x,SIDE,SOLE), .72, 'frame')
            for s in (-1,1):
                self.p.box((x,s*SIDE,SOLE),(.81,2.33,1.92),'edge')
            for y in (-4.95,-1.65,1.65,4.95):
                self.plate((x,y,DECK+.068), 4.8, 3.13, .25, 'deck', 3)
        for x in (-20.5,-12.75,-4.25,4.25,12.75,20.5):
            for y in (-4.95,-1.65,1.65,4.95):
                self.plate((x,y,DECK+.09), 3.25, 3.07, .21, 'deck', 3)
        for y in (-6.46,6.46):
            self.p.box((0,y,DECK+.25), (51,.16,.13), 'trim')
            with self.local((-25.4,y,DECK-.96)):
                self.p.pipe_pair(50.8, .28)
            for x in (-21,-14,-7,0,7,14,21):
                self.p.box((x,y,DECK+.324), (.52,.20,.026), 'oxide')
        for x in (-11.8, 11.8):
            for s in (-1,1):
                y=s*4.55
                self.group(f'clamp_{x:+g}_{s:+d}', 'clamp', 'anchored hydraulic jaw seats the unfinished hull')
                self.plate((x,y,DECK+.25), 2.85,2.6,.31, 'trim', 4)
                self.p.box((x,y,DECK+1.13), (2.1,1.4,1.5), 'edge')
                self.p.rod((x,y,DECK+.74),(x,s*3.48,1.45),.26,'trim')
                self.p.box((x,s*3.55,1.15), (1.7,1.45,.67), 'frame')
                self.p.box((x,s*3.21,1.81), (1.52,.58,.79), 'edge')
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
                               'glass_dark' if pane in (1,5) or (self.wreck and pane != 3) else
                               'glass_cold' if self.wreck else 'glass_warm')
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
            self.plate((x,y,10),7.35,3.45,.28,'plate2')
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

    def lamp(self, name, pos, ink, mode, target=None):
        socket = self.p.group
        with self.local(pos):
            direction = Vector((0,0,1)) if target is None else (Vector(target)-Vector(pos)).normalized()
            old = self.p.matrix
            self.p.matrix = old @ direction.to_track_quat('Z', 'Y').to_matrix().to_4x4()
            scale = .57 if target else .33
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
            if self.wreck and side == 1:
                break
            self.p.box((x,y,ROOF+1.89),(4.15,2.8,.93),'frame')
            for xx in (x-1.42,x+1.42):
                self.p.rod((xx,y-.53,ROOF+1.67),(xx,y+.53,ROOF+1.67),.41,'edge', n=14)
            self.plate((x,y,ROOF+2.47),3.94,2.80,.29,'plate2')
        self.lattice((x,-SIDE,ROOF+2.33),(x,1.2 if self.wreck else SIDE,ROOF+2.33),
                     4 if self.wreck else 8, 1.68)
        self.p.box((x,0,ROOF+.94), (2.17,2.9,1.25),'recess')
        self.p.rod((x-1.13,0,ROOF+.94),(x+1.13,0,ROOF+.94),.69,'trim',n=16)
        for dy in (-.55,.55):
            bottom=8.6 if not self.wreck else 12.15+dy
            self.p.rod((x,dy,ROOF+.62),(x+(.8 if self.wreck else .0),dy,bottom),.084,'edge',6)
        self.mark('anchor_winch',(x,0,ROOF+1.645),'hoist')
        if self.wreck:
            self.group('crane_fold','folded_crane','outboard trolley wing twisted down at the winch hinge')
            self.lattice((x,1.2,ROOF+2.33),(x+3.65,9.25,12.0),4,1.68,True)
            with self.local((x+.5,2.4,ROOF+1.28),'Y',.54):
                self.p.torn_plate(3.2,1.45)
            self.mark('anchor_fold',(x,1.5,ROOF+3.17),'damage')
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
                          'cold' if self.wreck else 'work',
                          'dark' if self.wreck and s>0 else 'steady',(x*.35,0,2.9))
        for i,x in enumerate((-34,0,34)):
            self.group(f'amber_mount_{i}','light_fixture','amber safety beacon on each of three portal crowns')
            z=ROOF+.76 if not self.wreck or i!=1 else ROOF-1.88
            self.lamp(f'amber_{i}',(x,0,z),'amber','dark' if self.wreck else 'blink')

    def scraps(self):
        for i,(x,y,z) in enumerate([(-3.1,12.5,14),(-6.6,13.3,17.2),(-10.8,15.1,18.0),
                                     (-9.3,10.5,15.65),(-2,18,11.9),(-6.6,19.2,15.9)]):
            name = f'debris_{i}'
            self.group(name,'drifting_debris','cold thick torn skin from the sheared bay')
            with self.local((x,y,z),'Y',i*.82+.16):
                self.p.torn_plate(.85+i*.14,.52+i*.075,thickness=.1, fold=.23)
            self.motion[name] = dict(type='drift', pivot=tuple(self.p.matrix @ Vector((x,y,z))), phase=i)

    def build(self):
        self.gantry()
        self.cradle()
        self.frame()
        for side in (-1,1):
            self.tower(side)
        self.service()
        self.crane()
        self.lamps()
        if self.wreck:
            self.scraps()
