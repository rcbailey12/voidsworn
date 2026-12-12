"""INT-SUN. Dimensions are fractions of each authored bay."""

# The hull uses forged strakes and iron. Keep the same material family in
# the rooms, with shadow between actual plates and warmth only at fixtures.
VIGIL = dict(
    panel='deck', frame='frame', hardware='machinery',
    plate=0.038, rib=0.065, hatch_width=0.44, hatch_height=0.73,
    risers=(-0.33, 0.33), cable_count=3,
    lamp='vigil_lamp', core_lens='vigil_core',
    # The sheet owns the allocated spaces. Fill these with human bays, not
    # the outer envelope for a reactor or the outline of a magazine.
    open_kinds=frozenset(('bridge', 'crew', 'gallery', 'hold')),
    clear_passages=frozenset(('in_gun_deck_passage',)),
)


def bastion_galleries(K):
    """Fit the side galleries under B3 in place of the single upper slab."""
    import bpy
    if 'in_fire_control_port' in K.cin.objects:
        return
    frames = ('35.5', '41', '47', '53', '59')
    replaced = {'fire_control', 'magazine_port', 'magazine_stbd', 'gun_deck'}
    replaced.update('frame_' + station for station in frames)
    for ob in list(K.cin.objects):
        if ob.name.removeprefix('in_').removeprefix('bh_').removeprefix('deck_') in replaced:
            bpy.data.objects.remove(ob, do_unlink=True)
    K.inside[:] = [row for row in K.inside if row.get('name') not in replaced]
    def x(station):
        return K.length * (0.5 - station / 100)
    for side, suffix in ((1, 'port'), (-1, 'stbd')):
        K.room('fire_control_' + suffix, 'bridge', x(64), x(33),
               *sorted((side*.72, side*1.56)), .27, .61)
        K.room('magazine_' + suffix, 'magazine', x(64), x(33),
               *sorted((side*.75, side*1.58)), -.42, .19)
    K.deck_box('gun_deck', -.48, x(66), x(30), 1.60, t=.11)
    for station in (33, 39.2, 45.4, 51.6, 57.8, 64):
        a = x(station)
        for side in (-1, 1):
            y = side * .69
            K.box(f'in_bh_portal_pier_{station}_{side}', a-.065, a+.065, y-.03, y+.03,
                  -.43, .45, 'frame', inside=True, ch=.012)
        K.box(f'in_bh_portal_tie_{station}', a-.06, a+.06, -.73, .73, .45, .54,
              'frame', inside=True, ch=.017)
        K.inside.append(dict(kind='bulkhead', name=f'hoist_frame_{station}', x=a))
    bpy.context.view_layer.update()


BASTION = dict(VIGIL, prepare=bastion_galleries, clear_passages=frozenset(),
               open_top=frozenset(('in_fire_control_port', 'in_fire_control_stbd')))
# Expose the command spaces at the spine roots. Keep magazine roofs and
# flight doors outside the passenger galleries, with the tram axis clear.
# Warden's forefoot curves up through the bottom corner of the bow marker.
WARDEN = dict(VIGIL, open_top={'in_command'}, clear_passages={'in_galleries'},
              floor_lift={'in_bow_stores': .05})
HARROW = dict(VIGIL, open_top={'in_command'}, clear_passages=set())
DAYBREAK = dict(VIGIL, open_top={'in_command'}, clear_passages={'in_upper_fwd_rooms'})
HEARTH = dict(VIGIL, open_top={'in_flight_control', 'in_central_tram'}, clear_passages={'in_central_tram'})
