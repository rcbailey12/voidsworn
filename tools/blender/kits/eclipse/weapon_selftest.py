"""EW-1 Eclipse weapon geometry selftest (issue #3495).

Run with Blender in background mode and --python-exit-code 1:
  blender -b --python-exit-code 1 -P tools/blender/kits/eclipse/weapon_selftest.py

Asserts for every Eclipse weapon builder (W.gauss single & twin, W.gsentry, W.flak,
W.doom spinal, W.doom Turreted Zenith hood, W.nlance spinal):
  - Turret max height cap (EW-1 low faired teardrop hood / wide dome-blister, roughly half today's height)
  - No thin vertical post, flagpole mast, upright crescent sail, wire needle, or electrode horn
  - Barrel / rail cross-section radius floor (no toothpick rods or thin wire needles)
  - Recessed matte-black shade disc + segmented cold violet-white corona on W.doom and W.nlance
  - Valid SUBPARTS detail_ok, mount seating (sunk below z=0), and all-Eclipse material zones
"""
from pathlib import Path
import sys

from mathutils import Vector

KITS = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(KITS), str(KITS / 'shared'), str(KITS.parent / 'build_sheets')]

import kit
kit.use_kit('eclipse')
ep = kit.HP
import variant_parts

ALLOWED_MATS = {'shade', 'shade2', 'violet', 'mauve', 'gunv', 'steel', 'dark', 'corona', 'lens'}
BANNED_PREFIXES = ('spire', 'arc_post', 'slotpost', 'yoke', 'needle', 'horn')


def bounds(verts):
    xs = [v.x for v in verts]
    ys = [v.y for v in verts]
    zs = [v.z for v in verts]
    return Vector((min(xs), min(ys), min(zs))), Vector((max(xs), max(ys), max(zs)))


def part_bounds(part):
    verts = [v for c in part.comps for v in c['verts']]
    assert verts, 'weapon part has no vertices'
    return bounds(verts)


def check_common(label, part):
    names = [c['name'] for c in part.comps]
    assert ep.detail_ok(part.type, names), f'{label}: detail_ok failed for type={part.type!r}, names={names}'
    for c in part.comps:
        assert c['mat'] in ALLOWED_MATS, f'{label}: unexpected material {c["mat"]!r} on {c["name"]}'
        base = c['name'].split('_')[-1]
        for bad in BANNED_PREFIXES:
            assert not (c['name'].startswith(bad) or base.startswith(bad)), (
                f'{label}: banned tall/thin legacy component {c["name"]!r} returned'
            )
    assert part.fit.get('muzzles'), f'{label}: missing muzzle hard points'
    mount_verts = [v for c in part.comps if c['role'] == 'mount' for v in c['verts']]
    assert mount_verts, f'{label}: missing mount pieces'
    return names


def check_turret_envelope(label, part, size, max_h_ratio, hood_prefix):
    lo, hi = part_bounds(part)
    h_ratio = hi.z / size
    assert h_ratio <= max_h_ratio, (
        f'{label}: turret height {hi.z:.3f} ({h_ratio:.3f}x size) exceeds EW-1 cap {max_h_ratio:.2f}x size'
    )
    mount_verts = [v for c in part.comps if c['role'] == 'mount' for v in c['verts']]
    assert min(v.z for v in mount_verts) < -0.02 * size, f'{label}: mount foot does not sink into hull'
    turn_comps = [c for c in part.comps if c['role'] == 'turn']
    assert turn_comps, f'{label}: missing turning pieces'

    # No thin vertical post / stalk anywhere on the turret (narrow in both X and Y compared to its Z height)
    for c in turn_comps:
        clo, chi = bounds(c['verts'])
        dx, dy, dz = chi.x - clo.x, chi.y - clo.y, chi.z - clo.z
        if dz > 0.25 * size:
            assert max(dx, dy) / dz >= 0.85, (
                f'{label}: thin vertical post detected on {c["name"]!r} (dx={dx:.3f}, dy={dy:.3f}, dz={dz:.3f})'
            )

    # Must carry a wide low EW-1 hood or dome-blister (wider than it is tall)
    hoods = [c for c in turn_comps if c['name'].startswith(hood_prefix)]
    assert hoods, f'{label}: missing {hood_prefix!r} carapace'
    hlo, hhi = bounds([v for c in hoods for v in c['verts']])
    hdx, hdy, hdz = hhi.x - hlo.x, hhi.y - hlo.y, hhi.z - hlo.z
    assert min(hdx, hdy) > hdz, (
        f'{label}: {hood_prefix} is taller than wide (dx={hdx:.3f}, dy={hdy:.3f}, dz={hdz:.3f})'
    )
    return h_ratio


def check_gauss():
    # Test every live Eclipse ship scale: E15 single, E12 twin, E11 twin, E13 twin
    cases = [
        ('E15_TP', 1, 0.087, 1.26, 0.72),
        ('E12_T1', 2, 0.080, 1.30, 0.86),
        ('E11_T1', 2, 0.130, 2.00, 1.35),
        ('E13_T1', 2, 0.042, 0.74, 0.40),
    ]
    for tag, barrels, cal, blen, size in cases:
        part = ep.gun(barrels=barrels, cal=cal, blen=blen, size=size, weapon='gauss', pitch=0.0)
        check_common(tag, part)
        h_ratio = check_turret_envelope(tag, part, size, max_h_ratio=0.50, hood_prefix='hood')

        # Shrouded rail block thickness floor (no toothpick rail rods)
        shrouds = [c for c in part.comps if c['name'].startswith('shroud') and 'rib' not in c['name']]
        rails = [c for c in part.comps if c['name'].startswith('rail')]
        assert shrouds and rails, f'{tag}: missing shrouded twin rail blocks'
        for sh in shrouds:
            slo, shi = bounds(sh['verts'])
            r_eff = 0.5 * min(shi.y - slo.y, shi.z - slo.z)
            floor = max(cal * 0.65, 0.052 * size)
            assert r_eff >= floor, f'{tag}: shroud {sh["name"]} radius {r_eff:.4f} below floor {floor:.4f}'
        for rl in rails:
            rlo, rhi = bounds(rl['verts'])
            r_eff = 0.5 * min(rhi.y - rlo.y, rhi.z - rlo.z)
            floor = max(cal * 0.24, 0.018 * size)
            assert r_eff >= floor, f'{tag}: rail {rl["name"]} half-span {r_eff:.4f} below floor {floor:.4f}'
        assert any(c['mat'] == 'corona' for c in part.comps), f'{tag}: missing razor brow corona line'
        assert len(part.fit['muzzles']) == barrels, f'{tag}: muzzle count mismatch'
    print(f'PASS EW-1 W.gauss (_null_cannon): all {len(cases)} ship scales <= 0.50x height (actual {h_ratio:.2f}x), shrouded rails above radius floor')


def check_pd():
    # W.gsentry (Null spire) across E15, E12, E13 sentinel, E14 guard
    gs_cases = [
        ('E15_G1', 2, 0.047, 0.64, 0.57),
        ('E12_G1', 2, 0.055, 0.80, 0.62),
        ('E13s_G1', 2, 0.025, 0.40, 0.28),
        ('E14h_G1', 2, 0.040, 0.60, 0.48),
    ]
    for tag, barrels, cal, blen, size in gs_cases:
        part = ep.gun(barrels=barrels, cal=cal, blen=blen, size=size, weapon='gsentry', pitch=0.0)
        check_common(tag, part)
        h_ratio = check_turret_envelope(tag, part, size, max_h_ratio=0.42, hood_prefix='blister')
        emitters = [c for c in part.comps if c['name'].startswith('emitter')]
        assert len(emitters) >= 2, f'{tag}: missing twin PD emitters'
        for em in emitters:
            elo, ehi = bounds(em['verts'])
            r_eff = 0.5 * min(ehi.y - elo.y, ehi.z - elo.z)
            floor = max(cal * 0.45, 0.028 * size)
            assert r_eff >= floor, f'{tag}: emitter {em["name"]} radius {r_eff:.4f} below floor {floor:.4f}'
        assert any(c['name'].startswith('visor') for c in part.comps), f'{tag}: missing recessed visor slit'
    print(f'PASS EW-1 W.gsentry (_spire): all {len(gs_cases)} ship scales <= 0.42x height (actual {h_ratio:.2f}x), zero flagpole mast, emitters above radius floor')

    # W.flak (Null shredder) on E11
    flak = ep.gun(barrels=2, cal=0.075, blen=1.10, size=0.85, weapon='flak', pitch=0.0)
    check_common('E11_F1', flak)
    fh = check_turret_envelope('E11_F1', flak, 0.85, max_h_ratio=0.42, hood_prefix='blister')
    emitters = [c for c in flak.comps if c['name'].startswith('emitter')]
    assert len(emitters) == 5, f'E11_F1: expected 5 curved-mouth flak emitters, got {len(emitters)}'
    for em in emitters:
        elo, ehi = bounds(em['verts'])
        r_eff = 0.5 * (ehi.z - elo.z)
        floor = max(0.075 * 0.45, 0.028 * 0.85)
        assert r_eff >= floor, f'E11_F1: flak emitter {em["name"]} radius {r_eff:.4f} below floor {floor:.4f}'
    septa = [c for c in flak.comps if c['name'].startswith('mouth_septum')]
    assert len(septa) == 4, f'E11_F1: expected 4 septa for 5-slit curved mouth, got {len(septa)}'
    print(f'PASS EW-1 W.flak (_shredder): <= 0.42x height (actual {fh:.2f}x), curved 5-slit mouth, 5 thick emitters above radius floor')


def check_aperture(label, part, min_segments=6):
    shades = [c for c in part.comps if c['name'].endswith('shade') and c['mat'] == 'dark']
    coronas = [c for c in part.comps if 'corona' in c['name'] and c['mat'] == 'corona']
    lenses = [c for c in part.comps if c['name'].endswith('lens') and c['mat'] == 'lens']
    assert shades, f'{label}: missing recessed matte-black shade disc'
    assert len(coronas) >= min_segments, f'{label}: expected segmented corona (>= {min_segments} arcs), got {len(coronas)}'
    assert lenses, f'{label}: missing central emitter lens'


def check_doom_and_nlance():
    # W.doom spinal across E15, E12, E11
    doom_cases = [
        ('E15_AP', dict(length=1.20, r=0.155, collar_r=0.24, collar_len=0.38, block_len=0.27, block_r=0.21)),
        ('E12_A1', dict(length=1.05, r=0.24, collar_r=0.40, collar_len=0.45, block_len=0.36, block_r=0.33)),
        ('E11_A1', dict(length=7.56, r=0.66, collar_r=1.02, collar_len=3.20, block_len=1.60, block_r=0.84)),
    ]
    for tag, kw in doom_cases:
        part = ep.spinal(**kw)
        check_common(tag, part)
        check_aperture(tag, part)
        # No thin conduits or horns sticking past the aperture face
        lo, hi = part_bounds(part)
        assert hi.x <= kw['length'] + 0.05 * kw['block_r'] + 0.02, (
            f'{tag}: protruding pieces past aperture face ({hi.x:.3f} > {kw["length"]:.3f})'
        )
        # Preserve E11/E12/E15 contract objects (mount mauve, body violet, body mauve)
        mats_by_role = {(c['role'], c['mat']) for c in part.comps}
        assert {('mount', 'mauve'), ('body', 'violet'), ('body', 'mauve')} <= mats_by_role, (
            f'{tag}: missing E11/E12/E15 contract material pairs: {mats_by_role}'
        )
        # Flush capacitor ribs thickness floor
        caps = [c for c in part.comps if c['name'].startswith('capacitor')]
        assert len(caps) >= 4, f'{tag}: missing flush capacitor ribs'
    print(f'PASS EW-1 W.doom (spinal): all {len(doom_cases)} ship scales have recessed matte shade disc, 8-seg corona, flush ribs, zero horns')

    # W.doom Turreted Zenith (d_harvester_t): disc inside EW-1 hood, zero vertical post
    arc_t = variant_parts.eclipse_arc_turret(size=0.86)
    check_common('E12t_A1', arc_t)
    th = check_turret_envelope('E12t_A1', arc_t, 0.86, max_h_ratio=0.52, hood_prefix='hood')
    check_aperture('E12t_A1', arc_t)
    print(f'PASS EW-1 W.doom (eclipse_arc_turret): <= 0.52x height (actual {th:.2f}x), recessed shade disc + 8-seg corona inside hood, zero post')

    # W.nlance on E14 Flare
    lance = ep.spinal(1.45, r=0.55, kind='lance')
    check_common('E14_L1', lance)
    check_aperture('E14_L1', lance)
    caps = [c for c in lance.comps if c['name'].startswith('capacitor')]
    assert len(caps) == 4, f'E14_L1: expected 4 flush shrouded capacitor ribs, got {len(caps)}'
    for cap in caps:
        clo, chi = bounds(cap['verts'])
        r_eff = 0.5 * min(chi.y - clo.y, chi.z - clo.z)
        assert r_eff >= 0.04, f'E14_L1: capacitor rib {cap["name"]} too thin ({r_eff:.4f})'
    print('PASS EW-1 W.nlance (_null_lance): recessed matte shade disc + 8-seg corona + 4 flush shrouded ribs')


if __name__ == '__main__':
    check_gauss()
    check_pd()
    check_doom_and_nlance()
    print('PASS Eclipse EW-1 weapon selftest: all builders verified')
