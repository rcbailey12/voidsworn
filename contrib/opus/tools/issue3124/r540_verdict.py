# Issue 3124: the R540 receipt's pass rule, kept free of Blender so a plain Python test can cover it (Artoo on PR 3143).
# r540_receipt.py builds the hull and calls verdict(); r540_verdict_selftest.py checks it on the recorded receipts.

# Hulls whose panels need no skin clip, with the reason (Board reviews this list).
ALLOW_UNCLIPPED = {
    'O3_11': 'the relay beacon is a chamfered box with flat faces between its panel stations, so clipping changes nothing; '
             'its hull is lofted from ring_fine (death seam) and its panels from ring, so the two share no vertex layout',
}


def verdict(faction, code, detail):
    """True when the default build carries the R540 surface.
    Eclipse: detail maps each machined skin to its counts; at least one skin with cut faces.
    Meridian: detail maps each module_panels job to {skin_clipped, laid}; every job laid and clipped (or allowed)."""
    if faction == 'eclipse':
        return bool(detail) and sum(d.get('cut_faces', 0) for d in detail.values()) > 0
    if faction == 'hegemony':
        allowed = code in ALLOW_UNCLIPPED
        return bool(detail) and all(d['laid'] > 0 and (d['skin_clipped'] or allowed) for d in detail.values())
    raise ValueError('%s is not a Meridian or Eclipse ship' % code)
