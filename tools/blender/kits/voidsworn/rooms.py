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

# The gun roof is the ceiling of Bastion's fire-control galleries. Its
# removal exposes the galleries and the hoist well between them.
BASTION = dict(VIGIL, clear_passages=frozenset(),
               open_top=frozenset(('in_fire_control_port', 'in_fire_control_stbd')))
