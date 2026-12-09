"""Variant assemblies of existing faction parts. No second copy of their shapes."""


def eclipse_arc_turret(size=0.86):
    """E12 Turreted Zenith (d_harvester_t): EW-1 faired teardrop hood carrying the recessed
    matte-black shade disc and segmented cold violet-white corona directly on the hidden
    traverse bearing ring (issue 3495: replaces the old vertical post + suspended column).
    """
    import kit
    from mathutils import Matrix
    ep = kit.HP
    s = float(size)
    base = ep.Part('gun')
    base.type = 'corona_arc'
    rr = 0.38 * s
    ep._turntable(base, s, rr, z_top=0.054)
    z_base = 0.036 * s
    # Low sculpted EW-1 teardrop carapace hood housing the corona arc emitter directly (no post)
    base.add('hood', 'turn', 'shade2', ep._teardrop_hood(
        rx_fore=0.44 * s, rx_aft=0.60 * s, ry=0.41 * s,
        z_base=z_base, height=0.45 * s, z_tail=0.11 * s,
        nose_flat=0.22, tail_taper=0.44, n=32, k=10, crown_exp=0.45, aft_drop=0.26, x_off=-0.02 * s))
    base.add('housing_crown', 'turn', 'violet', ep._teardrop_hood(
        rx_fore=0.35 * s, rx_aft=0.51 * s, ry=0.28 * s,
        z_base=z_base + 0.16 * s, height=0.295 * s, z_tail=z_base + 0.17 * s,
        nose_flat=0.22, tail_taper=0.52, n=28, k=8, crown_exp=0.52, aft_drop=0.28, x_off=-0.04 * s))
    # Flush curved capacitor ribs hugging both flanks of the teardrop hood (zero protruding boxes)
    for sgn in (1, -1):
        base.add('capacitor%d' % (sgn > 0), 'turn', 'gunv', ep._cheek_rib(
            rx_fore=0.43 * s, rx_aft=0.58 * s, ry=0.40 * s,
            z_lo=0.12 * s, z_hi=0.21 * s, side=sgn, x_off=-0.02 * s,
            tail_taper=0.44, proud=0.018 * s, depth=0.05 * s, n=12))
    # Recessed matte-black shade disc + razor 8-segment cold violet-white corona nestled cleanly into the hood mouth
    # Cowling clears the fixed plate (0.026 s) and bearing drum (0.054 s) cleanly through 360 deg (z_min ~ 0.067 s)
    zc = 0.252 * s
    x_face = 0.39 * s
    r_outer = 0.180 * s
    r_disc = 0.125 * s
    depth = 0.16 * s
    M_ap = Matrix.Translation((0.0, 0.0, zc))
    xlens = ep._eclipse_aperture(base, x_face=x_face, r_outer=r_outer, r_disc=r_disc, depth=depth,
                                 role='turn', prefix='arc_', mat_outer='shade2', mat_lip='violet',
                                 seg_corona=8, n=32, M=M_ap)
    base.fit = dict(
        muzzles=[ep.P((xlens, 0.0, zc))],
        pivot=ep.P((0.0, 0.0, zc)),
        trunnion=ep.P((0.12 * s, 0.0, zc)),
        reach=x_face + 0.08 * s,
        aim=ep.D((1.0, 0.0, 0.0)),
        up=ep.D((0.0, 0.0, 1.0)),
        mount='turret',
        radius=ep._fit_radius(base, exclude=()),
        bore=r_disc * 1.16,
    )
    return base
