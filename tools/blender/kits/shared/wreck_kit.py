"""Shared torn skin and wound layers for hard-surface kit wrecks.

Bare metal is reserved for the curled lip, soot for the exposed face near
the cut, and heat-discolored metal for the shoulders behind it.
"""

TEAR_PROFILE = ((.94,-.50,0),(.85,-.39,.26),(.98,-.26,.57),(.64,-.15,.43),
                (.22,-.04,.15),(.60,.08,-.19),(.38,.20,-.39),(.77,.34,-.10),(.95,.50,0))


def torn_skin(parts, length, width, thickness, fold, field='deck'):
    """A 3D cut-in with dark liner, curled skin and a few exposed deck ribs."""
    def point(p,t):
        u,v,z = p
        return ((t*u-.5)*length,v*width,z*t+fold*t*t*(.8+v*.4))

    for i,(a,b) in enumerate(zip(TEAR_PROFILE,TEAR_PROFILE[1:])):
        for lo,hi,zone in ((0,.42,field),(.42,.66,'heated_steel'),(.66,1,'scorch')):
            top = [point(a,lo),point(a,hi),point(b,hi),point(b,lo)]
            verts = [*top,*((u,v,z-thickness) for u,v,z in top)]
            parts.mesh('peeled_skin',verts,[(0,1,2,3)],zone)
            parts.mesh('backing',verts,[(7,6,5,4)],'recess',True)
            if hi == 1:
                parts.mesh('torn_lip',verts,[(1,5,6,2)],'bare_metal')
            if lo == 0:
                parts.mesh('root_hem',verts,[(3,7,4,0)],'frame')
            if i == 0:
                parts.mesh('side_hem',verts,[(0,4,5,1)],zone)
            if i == len(TEAR_PROFILE)-2:
                parts.mesh('side_hem',verts,[(2,6,7,3)],zone)
    for a in (TEAR_PROFILE[2],TEAR_PROFILE[6]):
        pts = [(x,y,z-thickness) for x,y,z in (point(a,t) for t in (.02,.48,.91))]
        for p,q in zip(pts,pts[1:]):
            parts.rod(p,q,.092,'frame',inside=True)
