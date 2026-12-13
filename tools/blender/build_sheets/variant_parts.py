"""Variant assemblies of existing faction parts. No second copy of their shapes."""


def eclipse_arc_turret(size=0.86):
    """E12 Turreted Zenith (d_harvester_t): EW-1 hull-fused faired teardrop carapace carrying the recessed
    matte-black shade disc and 8-segment cold violet-white corona flush on a concave-flared hull apron
    (issue 3495 run 5: zero undercut neck, machined violet/shade2 carapace matching Zenith's saddles).
    """
    import kit
    from mathutils import Matrix
    ep = kit.HP
    s = float(size)
    base = ep.Part('gun')
    base.type = 'corona_arc'
    r_well = 0.405 * s
    ep._hull_fused_cradle(base, s, r_well=r_well, foot_fore=0.47 * s, foot_aft=0.58 * s, foot_y=0.44 * s,
                          z_lip=0.044, z_sink=-0.14, x_off=-0.02, tail_taper=0.38, n=40, mat_fairing='violet')
    z_base = 0.040 * s
    # Low sculpted dent-free EW-1 teardrop carapace hood housing the corona arc emitter directly (no post)
    ep._add_machined_carapace(
        base, 'hood', rx_fore=0.44 * s, rx_aft=0.74 * s, ry=0.415 * s,
        z_base=z_base, height=0.43 * s, z_tail=z_base + 0.014 * s,
        nose_flat=0.20, tail_taper=0.44, n=40, crown_exp=0.54, aft_drop=0.14,
        x_off=-0.02 * s, u_seam=0.22, groove_d=0.009 * s, role='turn',
        mat_skirt='violet', mat_upper='violet', mat_seam='dark',
        spine_rib=True, crown_name='housing_crown', s=s,
        shape_p=1.44, apex_shift=0.18, mat_rib='shade2')
    # Flush curved capacitor ribs hugging both flanks of the teardrop hood cleanly (conformal, zero grazing)
    for sgn in (1, -1):
        base.add('capacitor%d' % (sgn > 0), 'turn', 'gunv', ep._cheek_rib(
            rx_fore=0.44 * s, rx_aft=0.74 * s, ry=0.415 * s,
            z_lo=z_base + 0.04 * s, z_hi=z_base + 0.11 * s, side=sgn, x_off=-0.02 * s,
            tail_taper=0.44, proud=0.012 * s, depth=0.045 * s, n=14,
            z_base=z_base, height=0.43 * s, z_tail=z_base + 0.014 * s,
            nose_flat=0.20, crown_exp=0.54, aft_drop=0.14, shape_p=1.44, apex_shift=0.18))
    # Recessed matte-black shade disc + razor 8-segment cold violet-white corona nestled flush into the hood mouth
    # Cowling clears the fixed cradle & bearing drum cleanly through 360 deg (z_min > mount z_max + 0.005 s)
    zc = 0.258 * s
    x_face = 0.41 * s
    r_outer = 0.178 * s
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
