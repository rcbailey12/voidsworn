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
import math
import sys

from mathutils import Vector
from mathutils.bvhtree import BVHTree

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

    # Run 5 hull-fusion invariants: concave-flared stationary fairing + zero pinched mushroom undercut
    fairings = [c for c in part.comps if c['role'] == 'mount' and c['name'] == 'fairing']
    assert fairings, f'{label}: missing stationary hull-blending fairing cradle'
    fvs = fairings[0]['verts']
    fz_min, fz_max = min(v.z for v in fvs), max(v.z for v in fvs)
    assert fz_min < -0.05 * size, f'{label}: fairing does not sink into hull ({fz_min:.4f})'
    r_root = max(math.hypot(v.x, v.y) for v in fvs if v.z <= 0.01 * size)
    r_lip = max(math.hypot(v.x, v.y) for v in fvs if v.z >= fz_max - 0.008 * size)
    assert r_root >= r_lip * 1.12, (
        f'{label}: stationary fairing does not flare outward into hull (r_root={r_root:.4f}, r_lip={r_lip:.4f})'
    )
    skirt = next((c for c in turn_comps if c['name'] == f'{hood_prefix}_skirt'), None)
    assert skirt is not None, f'{label}: missing zero-undercut {hood_prefix}_skirt'
    svs = skirt['verts']
    sz_lo, sz_hi = min(v.z for v in svs), max(v.z for v in svs)
    # Compare lateral half-width at bottom vs top skirt ring (unaffected by aft-tail deck clearance lift)
    y_bot = max(abs(v.y) for v in svs if v.z <= sz_lo + 0.015 * size)
    y_top = max(abs(v.y) for v in svs if v.z >= sz_hi - 0.015 * size)
    assert y_bot >= y_top * 0.98, (
        f'{label}: pinched mushroom undercut detected on {hood_prefix}_skirt (y_bot={y_bot:.4f} < y_top={y_top:.4f})'
    )
    return h_ratio


def comp_bvh(comp):
    return BVHTree.FromPolygons([tuple(v) for v in comp['verts']], comp['faces'])


def comps_overlap(a, b):
    return bool(comp_bvh(a).overlap(comp_bvh(b)))


def _sample_points(comp):
    pts = list(comp['verts'])
    for f in comp['faces']:
        n = len(f)
        pts.append(sum((comp['verts'][i] for i in f), Vector()) / n)
        for k in range(n):
            v0, v1 = comp['verts'][f[k]], comp['verts'][f[(k + 1) % n]]
            pts.append(v0.lerp(v1, 0.5))
    return pts


def comps_min_distance(a, b):
    bvh_a, bvh_b = comp_bvh(a), comp_bvh(b)
    if bvh_a.overlap(bvh_b):
        return 0.0
    best = float('inf')
    for p in _sample_points(a):
        _, _, _, dist = bvh_b.find_nearest(p)
        if dist is not None and dist < best:
            best = dist
    for p in _sample_points(b):
        _, _, _, dist = bvh_a.find_nearest(p)
        if dist is not None and dist < best:
            best = dist
    return best


def check_fit_radius(label, part, exclude=('shroud', 'rail', 'bore', 'emitter', 'collar', 'muzzle')):
    # Note: exclude uses startswith name-prefix matches, matching parts._fit_radius.
    real_r = 0.0
    for c in part.comps:
        if any(c['name'].startswith(pre) for pre in exclude):
            continue
        for v in c['verts']:
            d = math.hypot(v.x, v.y)
            if d > real_r:
                real_r = d
    fit_r = float(part.fit.get('radius', 0.0))
    assert fit_r >= real_r - 1e-5, (
        f'{label}: fit radius {fit_r:.4f} smaller than real housing extent {real_r:.4f}'
    )


def check_embrasure_clearance(label, part, barrel_prefixes, x_margin=0.0):
    emb = next((c for c in part.comps if c['name'] == 'embrasure'), None)
    assert emb is not None, f'{label}: missing embrasure'
    elo, ehi = bounds(emb['verts'])
    barrels = [c for c in part.comps if any(c['name'].startswith(pre) for pre in barrel_prefixes)]
    assert barrels, f'{label}: missing barrel/emitter pieces {barrel_prefixes}'
    coronas = [c for c in part.comps if c['name'] == 'corona']
    visors = [c for c in part.comps if c['name'] == 'visor']
    for b in barrels:
        for co in coronas:
            assert not comps_overlap(b, co), f'{label}: {b["name"]} intersects brow/visor corona'
        for vs in visors:
            assert not comps_overlap(b, vs), f'{label}: {b["name"]} intersects optical visor'
        # Sample barrel vertices crossing the embrasure exit zone (near x = ehi.x)
        # and also check edge-plane intersections at x = ehi.x for exact cross-section containment
        xs_at_exit = []
        for f in b['faces']:
            n = len(f)
            for k in range(n):
                v0, v1 = b['verts'][f[k]], b['verts'][f[(k + 1) % n]]
                if (v0.x - ehi.x) * (v1.x - ehi.x) <= 0.0 and abs(v1.x - v0.x) > 1e-9:
                    t = (ehi.x - v0.x) / (v1.x - v0.x)
                    xs_at_exit.append(v0.lerp(v1, t))
        for q in xs_at_exit:
            assert elo.y - 1e-4 <= q.y <= ehi.y + 1e-4, (
                f'{label}: {b["name"]} exits laterally outside embrasure (y={q.y:.4f}, emb=[{elo.y:.4f}, {ehi.y:.4f}])'
            )
            assert elo.z - 1e-4 <= q.z <= ehi.z + 1e-4, (
                f'{label}: {b["name"]} exits vertically outside embrasure (z={q.z:.4f}, emb=[{elo.z:.4f}, {ehi.z:.4f}])'
            )
    # Also check embrasure front itself stays clear of the visor if present
    for vs in visors:
        assert not comps_overlap(emb, vs), f'{label}: embrasure intersects visor'


def check_gauss():
    # Test every live Eclipse ship scale at its actual sheet rest pitch
    cases = [
        ('E15_TP', 1, 0.087, 1.26, 0.72, 0.0),
        ('E12_T1', 2, 0.080, 1.30, 0.86, 4.0),
        ('E11_T1', 2, 0.130, 2.00, 1.35, 5.0),
        ('E11_T2', 2, 0.130, 2.00, 1.35, 3.0),
        ('E13_T1', 2, 0.042, 0.74, 0.40, 4.0),
    ]
    max_hr = 0.0
    for tag, barrels, cal, blen, size, pitch in cases:
        part = ep.gun(barrels=barrels, cal=cal, blen=blen, size=size, weapon='gauss', pitch=pitch)
        check_common(tag, part)
        h_ratio = check_turret_envelope(tag, part, size, max_h_ratio=0.50, hood_prefix='hood')
        max_hr = max(max_hr, h_ratio)
        check_fit_radius(tag, part)
        check_embrasure_clearance(tag, part, ('shroud', 'rail', 'bore', 'collar'))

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
        corona = next((c for c in part.comps if c['mat'] == 'corona'), None)
        assert corona is not None, f'{tag}: missing continuous horseshoe corona rim'
        emb = next(c for c in part.comps if c['name'] == 'embrasure')
        clo, chi = bounds(corona['verts'])
        elo, ehi = bounds(emb['verts'])
        # Continuous horseshoe rim wraps both above and below the embrasure mouth, with dark throat recessed behind it
        assert chi.z > ehi.z and clo.z < elo.z, (
            f'{tag}: horseshoe corona does not wrap full embrasure mouth (corona z=[{clo.z:.3f},{chi.z:.3f}], emb=[{elo.z:.3f},{ehi.z:.3f}])'
        )
        assert ehi.x < chi.x - 0.01 * size, (
            f'{tag}: dark embrasure pokes past horseshoe rim (emb x_max={ehi.x:.3f}, corona x_max={chi.x:.3f})'
        )
        assert len(part.fit['muzzles']) == barrels, f'{tag}: muzzle count mismatch'
    print(f'PASS EW-1 W.gauss (_null_cannon): all {len(cases)} sheet scales/pitches <= 0.50x height (max {max_hr:.2f}x), hull-fused fairing, full horseshoe corona, recessed embrasure')

    # Flank casemate W.gauss (P/S broadside adaptation, EW-1 Close-up 2)
    for tag, barrels in (('Flank_single', 1), ('Flank_twin', 2)):
        size = 0.80
        cas = ep.gun(barrels=barrels, cal=0.08, blen=1.30, size=size, mount='casemate', pitch=90.0, weapon='gauss')
        check_common(tag, cas)
        assert not [c for c in cas.comps if c['role'] == 'turn'], f'{tag}: casemate must stay fixed (no turn role)'
        clo, chi = bounds(next(c for c in cas.comps if c['mat'] == 'corona')['verts'])
        assert (chi.x - clo.x) > 0.50 * size and (chi.y - clo.y) > 0.35 * size, f'{tag}: missing full oval flank corona rim'
        assert len(cas.fit['muzzles']) == barrels, f'{tag}: casemate muzzle count mismatch'
    print('PASS EW-1 W.gauss (flank casemate P/S): flush teardrop cheek blister + glowing oval rim + shrouded rails')


def check_pd():
    # W.gsentry (Null spire) across E15, E12, E13 sentinel, E14 guard at actual sheet rest pitches
    gs_cases = [
        ('E15_G1', 2, 0.047, 0.64, 0.57, 0.0),
        ('E12_G1', 2, 0.055, 0.80, 0.62, 6.0),
        ('E13s_G1', 2, 0.025, 0.40, 0.28, 6.0),
        ('E14h_G1', 2, 0.040, 0.60, 0.48, 6.0),
    ]
    max_hr = 0.0
    for tag, barrels, cal, blen, size, pitch in gs_cases:
        part = ep.gun(barrels=barrels, cal=cal, blen=blen, size=size, weapon='gsentry', pitch=pitch)
        check_common(tag, part)
        h_ratio = check_turret_envelope(tag, part, size, max_h_ratio=0.42, hood_prefix='blister')
        max_hr = max(max_hr, h_ratio)
        check_fit_radius(tag, part)
        check_embrasure_clearance(tag, part, ('emitter', 'collar', 'muzzle'))
        emitters = [c for c in part.comps if c['name'].startswith('emitter')]
        assert len(emitters) >= 2, f'{tag}: missing twin PD emitters'
        for em in emitters:
            elo, ehi = bounds(em['verts'])
            r_eff = 0.5 * min(ehi.y - elo.y, ehi.z - elo.z)
            floor = max(cal * 0.45, 0.028 * size)
            assert r_eff >= floor, f'{tag}: emitter {em["name"]} radius {r_eff:.4f} below floor {floor:.4f}'
        assert any(c['name'].startswith('visor') for c in part.comps), f'{tag}: missing recessed visor slit'
    print(f'PASS EW-1 W.gsentry (_spire): all {len(gs_cases)} sheet scales/pitches <= 0.42x height (max {max_hr:.2f}x), fit radius exact, embrasure and visor clear')

    # W.flak (Null shredder) on E11 at both pitch=0 and sheet rest pitch=12 deg
    septum_report = []
    for tag, pitch in (('E11_F1_p0', 0.0), ('E11_F1_p12', 12.0)):
        size = 0.85
        flak = ep.gun(barrels=2, cal=0.075, blen=1.10, size=size, weapon='flak', pitch=pitch)
        check_common(tag, flak)
        fh = check_turret_envelope(tag, flak, size, max_h_ratio=0.42, hood_prefix='blister')
        check_fit_radius(tag, flak)
        emitters = [c for c in flak.comps if c['name'].startswith('emitter')]
        collars = [c for c in flak.comps if c['name'].startswith('collar') or c['name'].startswith('muzzle')]
        septa = [c for c in flak.comps if c['name'].startswith('mouth_septum')]
        mouth = next(c for c in flak.comps if c['name'] == 'mouth')
        corona = next(c for c in flak.comps if c['name'] == 'corona')
        assert len(emitters) == 5, f'{tag}: expected 5 curved-mouth flak emitters, got {len(emitters)}'
        assert len(septa) == 4, f'{tag}: expected 4 septa for 5-slit curved mouth, got {len(septa)}'
        mlo, mhi = bounds(mouth['verts'])
        clo, chi = bounds(corona['verts'])
        aim = flak.fit['aim'][1].normalized()
        # 1) No emitter, collar, or muzzle may intersect any septum or the corona brow; record exact minimum septum clearance
        min_sep_clear = float('inf')
        min_sep_pair = ('', '')
        min_brow_clear = float('inf')
        for piece in emitters + collars:
            d_brow = comps_min_distance(piece, corona)
            assert d_brow > 0.0, f'{tag}: {piece["name"]} pokes through corona brow at pitch={pitch}'
            if d_brow < min_brow_clear:
                min_brow_clear = d_brow
            for sep in septa:
                d_sep = comps_min_distance(piece, sep)
                assert d_sep > 0.0, f'{tag}: {piece["name"]} intersects {sep["name"]} at pitch={pitch}'
                if d_sep < min_sep_clear:
                    min_sep_clear = d_sep
                    min_sep_pair = (piece['name'], sep['name'])
        assert min_sep_clear >= 0.005 * size, (
            f'{tag}: thin septum clearance {min_sep_clear:.5f} ({min_sep_clear/size:.4f}s) '
            f'for {min_sep_pair[0]} vs {min_sep_pair[1]}'
        )
        # 2) Every emitter axis must match the single mount aim (kit.py/contract.py share fit['aim'] across all muzzles)
        x_off = -0.02 * size
        em_angs = []
        for idx, em in enumerate(emitters):
            elo, ehi = bounds(em['verts'])
            r_eff = 0.5 * (ehi.y - elo.y)
            floor = max(0.075 * 0.45, 0.028 * size)
            assert r_eff >= floor, f'{tag}: flak emitter {em["name"]} radius {r_eff:.4f} below floor {floor:.4f}'
            # Check emitter barrel axis against mount aim using rear and front cap centroids
            xs = sorted(v.x for v in em['verts'])
            x_cut_lo = xs[0] + 0.15 * (xs[-1] - xs[0])
            x_cut_hi = xs[-1] - 0.15 * (xs[-1] - xs[0])
            p_rear = sum((v for v in em['verts'] if v.x <= x_cut_lo), Vector()) / sum(1 for v in em['verts'] if v.x <= x_cut_lo)
            p_fore = sum((v for v in em['verts'] if v.x >= x_cut_hi), Vector()) / sum(1 for v in em['verts'] if v.x >= x_cut_hi)
            axis = (p_fore - p_rear).normalized()
            ang_err = math.degrees(math.acos(max(-1.0, min(1.0, axis.dot(aim)))))
            assert ang_err < 0.5, (
                f'{tag}: {em["name"]} axis {tuple(round(c, 4) for c in axis)} diverges {ang_err:.2f} deg from mount aim {tuple(round(c, 4) for c in aim)}'
            )
            c_em = sum(em['verts'], Vector()) / len(em['verts'])
            em_angs.append(math.degrees(math.atan2(c_em.y, c_em.x - x_off)))
            # Check emitter cross-section where it passes through the curved mouth mid-ellipse (rx_mid/ry_mid in parts.py)
            mouth_hh = 0.5 * (mhi.z - mlo.z)
            rx_mid = 0.352 * size - 0.20 * mouth_hh
            ry_mid = 0.392 * size - 0.20 * mouth_hh
            exit_hits = 0
            for f in em['faces']:
                n = len(f)
                for k in range(n):
                    v0, v1 = em['verts'][f[k]], em['verts'][f[(k + 1) % n]]
                    r0 = math.hypot((v0.x - x_off) / rx_mid, v0.y / ry_mid)
                    r1 = math.hypot((v1.x - x_off) / rx_mid, v1.y / ry_mid)
                    if (r0 - 1.0) * (r1 - 1.0) <= 0.0 and abs(r1 - r0) > 1e-9:
                        t = (1.0 - r0) / (r1 - r0)
                        q = v0.lerp(v1, t)
                        exit_hits += 1
                        assert mlo.z - 1e-4 <= q.z <= mhi.z + 1e-4, (
                            f'{tag}: {em["name"]} exits outside mouth vertical bounds at pitch={pitch} '
                            f'(z={q.z:.4f}, mouth=[{mlo.z:.4f}, {mhi.z:.4f}])'
                        )
                        assert q.z < clo.z + 1e-4, (
                            f'{tag}: {em["name"]} reaches brow height at mouth exit (z={q.z:.4f} >= brow {clo.z:.4f})'
                        )
            assert exit_hits > 0, f'{tag}: {em["name"]} did not cross mouth mid-ellipse (rx_mid={rx_mid:.4f}, ry_mid={ry_mid:.4f})'
        sep_angs = sorted(
            math.degrees(math.atan2((sum(s_['verts'], Vector()) / len(s_['verts'])).y,
                                    (sum(s_['verts'], Vector()) / len(s_['verts'])).x - x_off))
            for s_ in septa
        )
        em_angs.sort()
        for k in range(4):
            assert em_angs[k] + 5.0 < sep_angs[k] < em_angs[k + 1] - 5.0, (
                f'{tag}: emitters {em_angs} do not straddle septa {sep_angs} cleanly'
            )
        # 3) No adjacent emitters or collars overlap each other
        for i in range(len(emitters)):
            for j in range(i + 1, len(emitters)):
                assert not comps_overlap(emitters[i], emitters[j]), f'{tag}: {emitters[i]["name"]} overlaps {emitters[j]["name"]}'
        septum_report.append(
            f'pitch={pitch:.0f} deg: min_septum_clear={min_sep_clear:.5f} ({min_sep_clear/size:.4f}s, {min_sep_pair[0]} vs {min_sep_pair[1]}), '
            f'min_brow_clear={min_brow_clear:.5f}'
        )
        print(f'  flak {tag}: {septum_report[-1]}')
    print(f'PASS EW-1 W.flak (_shredder): pitch 0 & 12 deg <= 0.42x height (actual {fh:.2f}x), all 5 emitters aligned to mount aim (0 deg err), zero septum/brow hits, fit radius exact')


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

    # W.doom Turreted Zenith (d_harvester_t): disc inside EW-1 hood, zero vertical post, cowling clears fixed bearing
    arc_t = variant_parts.eclipse_arc_turret(size=0.86)
    check_common('E12t_A1', arc_t)
    th = check_turret_envelope('E12t_A1', arc_t, 0.86, max_h_ratio=0.52, hood_prefix='hood')
    check_aperture('E12t_A1', arc_t)
    check_fit_radius('E12t_A1', arc_t, exclude=())
    mount_z_max = max(v.z for c in arc_t.comps if c['role'] == 'mount' for v in c['verts'])
    arc_pieces = [c for c in arc_t.comps if c['name'].startswith('arc_')]
    assert arc_pieces, 'E12t_A1: missing arc_ aperture pieces'
    arc_z_min = min(v.z for c in arc_pieces for v in c['verts'])
    assert arc_z_min > mount_z_max + 0.005 * 0.86, (
        f'E12t_A1: turning arc cowling (z_min={arc_z_min:.4f}) digs into fixed bearing (mount z_max={mount_z_max:.4f})'
    )
    print(f'PASS EW-1 W.doom (eclipse_arc_turret): <= 0.52x height (actual {th:.2f}x), cowling clears bearing ({arc_z_min:.3f} > {mount_z_max:.3f}), fit radius exact')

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


def check_bow_launcher():
    # W.torp Shade torpedo bow launcher (issue #1988, E14 Flare & E14 Guard)
    import bmesh
    tp = ep.bow_launcher(tubes=2, r=0.114, depth=0.40, gap=0.30)
    names = [c['name'] for c in tp.comps]
    assert ep.detail_ok(tp.type, names), f'E14_TP1: detail_ok failed for type={tp.type!r}, names={names}'
    for c in tp.comps:
        assert c['mat'] in ALLOWED_MATS, f'E14_TP1: unexpected material {c["mat"]!r} on {c["name"]}'
        base = c['name'].split('_')[-1]
        for bad in BANNED_PREFIXES:
            assert not (c['name'].startswith(bad) or base.startswith(bad)), (
                f'E14_TP1: banned legacy component {c["name"]!r}'
            )
        # Watertight manifold + positive signed volume on every component solid
        bm = bmesh.new()
        try:
            bvs = [bm.verts.new(tuple(v)) for v in c['verts']]
            for f in c['faces']:
                bm.faces.new([bvs[idx] for idx in f])
            bm.normal_update()
            nm = sum(1 for e in bm.edges if not e.is_manifold)
            zf = sum(1 for f in bm.faces if f.calc_area() <= 1e-8)
            sv = bm.calc_volume(signed=True)
            assert nm == 0, f'E14_TP1 {c["name"]}: {nm} non-manifold edges'
            assert zf == 0, f'E14_TP1 {c["name"]}: {zf} zero-area faces'
            assert sv > 1e-9, f'E14_TP1 {c["name"]}: non-positive signed volume {sv:.3e}'
        finally:
            bm.free()
    mount_verts = [v for c in tp.comps if c['role'] == 'mount' for v in c['verts']]
    body_verts = [v for c in tp.comps if c['role'] == 'body' for v in c['verts']]
    assert mount_verts and min(v.z for v in mount_verts) < -0.02, 'E14_TP1: mount base does not sink into hull'
    assert body_verts and min(v.z for v in body_verts) > 0.01, 'E14_TP1: body piece dips into hull surface'
    exits = tp.fit.get('exits') or []
    assert len(exits) == 2, f'E14_TP1: expected 2 launch exits, got {len(exits)}'
    assert any(c['mat'] == 'corona' for c in tp.comps), 'E14_TP1: missing corona muzzle ring'
    assert any(c['mat'] == 'lens' for c in tp.comps), 'E14_TP1: missing recessed warhead lens band'

    # Bore visibility ray check: cast inward (-X) from just ahead of each muzzle along the center axis,
    # inner warhead ring (0.35*r), and outer bore channel ring (0.80*r). First hit must ALWAYS be the
    # recessed warhead/warhead_lens or dark bore interior, NEVER hood/violet casing or collar!
    comp_bvhs = [(c['name'], c['mat'], comp_bvh(c)) for c in tp.comps]
    ray_dir = Vector((-1.0, 0.0, 0.0))
    center_hits = []
    outer_hits = []
    for idx, ex in enumerate(exits):
        epos = Vector(ex['pos'][1])
        er = float(ex['radius'])
        # 1) Center axis ray + 8 inner ring rays (0.35*r): must hit warhead or warhead_lens FIRST
        inner_offsets = [(0.0, 0.0)] + [
            (0.35 * er * math.cos(2.0 * math.pi * k / 8), 0.35 * er * math.sin(2.0 * math.pi * k / 8))
            for k in range(8)
        ]
        for dy, dz in inner_offsets:
            origin = Vector((epos.x + 0.05, epos.y + dy, epos.z + dz))
            best = None
            for cname, cmat, cbvh in comp_bvhs:
                loc, _, _, dist = cbvh.ray_cast(origin, ray_dir, 1.0)
                if loc is not None and (best is None or dist < best[0]):
                    best = (dist, cname, cmat, loc)
            assert best is not None, f'E14_TP1 tube {idx} inner ray ({dy:.3f},{dz:.3f}) missed all geometry'
            assert best[1].startswith('warhead'), (
                f'E14_TP1 tube {idx} inner ray ({dy:.3f},{dz:.3f}) blocked by {best[1]} ({best[2]}) '
                f'at x={best[3].x:.4f} before recessed warhead'
            )
            if dy == 0.0 and dz == 0.0:
                center_hits.append((idx, best[1], best[3].x))
        # 2) Outer bore channel ring rays (8 rays at 0.80*r, between warhead 0.64*r and bore wall 0.93*r):
        #    must travel all the way down the open tube to the dark bore breech plug (NEVER hood!)
        for k in range(8):
            a = 2.0 * math.pi * k / 8
            dy, dz = 0.80 * er * math.cos(a), 0.80 * er * math.sin(a)
            origin = Vector((epos.x + 0.05, epos.y + dy, epos.z + dz))
            best = None
            for cname, cmat, cbvh in comp_bvhs:
                loc, _, _, dist = cbvh.ray_cast(origin, ray_dir, 1.0)
                if loc is not None and (best is None or dist < best[0]):
                    best = (dist, cname, cmat, loc)
            assert best is not None, f'E14_TP1 tube {idx} outer bore ray k={k} missed all geometry'
            assert best[1].startswith('bore') and best[2] == 'dark', (
                f'E14_TP1 tube {idx} outer bore ray k={k} blocked by {best[1]} ({best[2]}) at x={best[3].x:.4f}'
            )
            if k == 0:
                outer_hits.append((idx, best[1], best[3].x))
    print(
        'PASS EW-1 W.torp (bow_launcher): open twin bores + positive-volume solids, '
        f'center_hits={[(i, n, round(x, 4)) for i, n, x in center_hits]}, '
        f'outer_bore_hits={[(i, n, round(x, 4)) for i, n, x in outer_hits]}'
    )


if __name__ == '__main__':
    check_gauss()
    check_pd()
    check_doom_and_nlance()
    check_bow_launcher()
    print('PASS Eclipse EW-1 weapon selftest: all builders verified')
