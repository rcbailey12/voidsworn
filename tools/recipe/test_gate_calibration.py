"""Unit tests for Issue #5342 (BUNDLE-B1) gate calibration: surface_gate, bake_margin_check, density."""
import contextlib, io, json, pathlib, tempfile, unittest
import numpy as np
import bake_margin_check as BMC
import density as DN
import surface_gate as SG


class GateCalibrationTests(unittest.TestCase):
    def test_surface_gate_eclipse_obsidian_vs_unbaked_hole(self):
        mask = np.zeros((64, 64), bool)
        mask[20:44, 20:44] = True
        base = np.full((64, 64, 3), (0, 0, 1), np.uint8)
        orm = np.full((64, 64, 3), (200, 170, 74), np.uint8)
        normal = np.full((64, 64, 3), (128, 128, 255), np.uint8)
        ok_data = SG.paint(mask, mask, base, orm, normal, 1.0)
        self.assertEqual((ok_data['empty_texel_pct'], ok_data['gutter_1_2_albedo_pct'], ok_data['gutter_3_16_albedo_pct']), (0.0, 0.0, 0.0))
        hole_b, hole_o = base.copy(), orm.copy()
        hole_b[24:28, 24:28] = hole_o[24:28, 24:28] = 0
        self.assertGreater(SG.paint(mask, mask, hole_b, hole_o, normal, 1.0)['empty_texel_pct'], 0.0)
        gut_b, gut_o = base.copy(), orm.copy()
        gut_b[:20] = gut_o[:20] = 0
        gut = SG.paint(mask, mask, gut_b, gut_o, normal, 1.0)
        self.assertTrue(gut['gutter_1_2_albedo_pct'] > 0.0 and gut['gutter_3_16_albedo_pct'] > 0.0)

    def test_surface_gate_faction_deck_limits(self):
        self.assertEqual(SG.DECK_LIMIT_DEFAULT, 4.0)
        self.assertEqual(SG.DECK_LIMIT, dict(voidsworn=4.0, hegemony=4.0, deathless=4.0, corsair=6.0, ithar=6.0, chorus=8.0))

    def test_bake_margin_obsidian_passes_and_zero_orm_hole_fails(self):
        cov = np.zeros((32, 32), bool)
        cov[8:24, 8:24] = True
        labels = cov.astype(np.int32)
        obs_alb = np.full((32, 32, 3), (0, 0, 1), np.uint8)
        obs_orm = np.full((32, 32, 3), (200, 170, 74), np.uint8)
        row = BMC.measure_maps(obs_alb, obs_orm, cov, labels, 1)
        self.assertEqual((row['black_on_islands'], row['black_in_ring']), (0, 0))
        self.assertEqual(BMC.evaluate({'hull': row}, 'D20'), [])
        hole_alb, hole_orm = obs_alb.copy(), obs_orm.copy()
        hole_alb[12:14, 12:14] = hole_orm[12:14, 12:14] = 0
        bad_row = BMC.measure_maps(hole_alb, hole_orm, cov, labels, 1)
        self.assertEqual((bad_row['black_on_islands'], bad_row['ao_zero_on_islands']), (4, 4))
        self.assertTrue(BMC.evaluate({'hull': bad_row}, 'D20'))
        ring_alb, ring_orm = obs_alb.copy(), obs_orm.copy()
        ring_alb[:8] = ring_orm[:8] = 0
        ring_row = BMC.measure_maps(ring_alb, ring_orm, cov, labels, 1)
        self.assertTrue(ring_row['black_in_ring'] > 0 and BMC.evaluate({'hull': ring_row}, 'D20'))

    def test_density_mesh_info_only_paint_strict(self):
        hull = dict(tris_per_unit2=100.0, edges_per_unit2=50.0, texels_per_unit2=4000.0, paint_detail_share=.30)
        mesh_low = dict(hull=dict(hull), gun=dict(hull, tris_per_unit2=40.0, edges_per_unit2=20.0))
        paint_low = dict(hull=dict(hull), gun=dict(hull, texels_per_unit2=2000.0))
        s_mesh, s_paint = DN.summarize(mesh_low), DN.summarize(paint_low)
        self.assertTrue(s_mesh['ok'] and s_mesh['mesh_flags_info_only'] and not s_mesh['paint_flags'] and len(s_mesh['mesh_flags']) == 2)
        self.assertTrue(not s_paint['ok'] and len(s_paint['paint_flags']) == 1)
        self.assertEqual((DN.exit_code(s_mesh), DN.exit_code(s_paint)), (0, 1))
        with tempfile.TemporaryDirectory(prefix='density_cli_') as tmp:
            p_mesh, p_paint = pathlib.Path(tmp, 'mesh.json'), pathlib.Path(tmp, 'paint.json')
            p_mesh.write_text(json.dumps(dict(summary=s_mesh, types=mesh_low)), encoding='utf-8')
            p_paint.write_text(json.dumps(dict(summary=s_paint, types=paint_low)), encoding='utf-8')
            with contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual((DN.main([str(p_mesh)]), DN.main([str(p_paint)]), DN.main(['--report-only', str(p_paint)])), (0, 1, 0))


if __name__ == '__main__':
    unittest.main()
