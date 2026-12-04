"""Refs #2956. Exercise the private pilot route without using the GPU."""

from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[3]
SCRIPT = ROOT / 'contrib/opus/pc/look_variants/pilot.py'
sys.path.insert(0, str(SCRIPT.parent))
import pilot


class LookVariantsTest(unittest.TestCase):
    def test_dry_run_lists_six_frames_per_hull(self):
        with TemporaryDirectory(prefix='look-2956-') as tmp:
            leg = Path(tmp)
            output = subprocess.check_output([sys.executable, '-B', SCRIPT, 'dry-run', leg], text=True)
            names = [f'bench/moments/{moment}_{code}__c{cam}.png'
                     for moment in ('intact', 'hit', 'death') for code in ('B21_11', 'I15_11') for cam in (26, 170)]
            self.assertCountEqual(pilot.read(leg / 'frames.json'), names)
            self.assertCountEqual(output.splitlines()[1:], names)
            self.assertFalse((leg / 'bench').exists())
            config = pilot.read(leg / 'rows.json')
            shared = {row['id']: row for row in pilot.read(ROOT / 'godot' / pilot.DAMAGE_ROWS)['rows']}
            self.assertEqual(config['cameras'], [26, 170])
            for row in config['rows']:
                moment, code = row['id'].split('_', 1)
                self.assertTrue(row['strict'])
                if moment == 'intact':
                    self.assertEqual((row['label'], row['do'], row['windows']), (f'{code} intact', 'hold', [['event', .2, 1]]))
                else:
                    prefix = {'hit': 'w2a', 'death': 'w2d'}[moment]
                    source = shared[f'{prefix}_{code}']
                    self.assertEqual(row, dict(source, id=row['id'], strict=True, key=0, windows=source['windows'][-1:]))

    def test_real_route_checks_and_stamps_each_frame(self):
        pin = 'a' * 40
        rig = dict(rendered_game_commit=pin, bench_sha256='test bench', battle_grade=False)
        code = 'B21_11'
        asset = {'stage': 'variant bake, not installed'}
        rows_seen = []

        def fake_bench(_log, _seconds, _godot, *args, env):
            self.assertEqual(env['PICTURE_PREVIEW_ASSET'], '1')
            self.assertEqual(env['PICTURE_SOURCE_REPO'], str(game))
            out = args[args.index('--out') + 1]
            self.assertEqual(args[args.index('--part') + 1], 'moments')
            config = pilot.read(args[args.index('--moments') + 1])
            (out / 'moments').mkdir(parents=True)
            stills = []
            for row in config['rows']:
                rows_seen.append(row)
                for cam in config['cameras']:
                    file = f'moments/{row["id"]}__c{cam}.png'
                    (out / file).touch()
                    pilot.write(pilot.sidecar(out / file), dict(source_commit=pin, source_dirty=False,
                                                                stage='pre-merge capture'))
                    stills.append(dict(id=row['id'], code=code, cam=cam, file=file, sim_only=False))
            pilot.write(out / 'bench.json', dict(commit=pin, bench_sha256=rig['bench_sha256'], stills=stills,
                                                  adapter='RTX 5080', fleet_lighting=True, ship_look_v2=True,
                                                  wounds_v2=True))
            return 'LOOK_BENCH_DONE'

        with TemporaryDirectory(prefix='look-2956-') as tmp:
            game, leg = Path(tmp) / 'godot', Path(tmp) / 'preview'
            (game / 'tools').mkdir(parents=True)
            (game / 'bench').mkdir()
            shutil.copyfile(ROOT / 'godot' / pilot.DAMAGE_ROWS, game / pilot.DAMAGE_ROWS)
            # Test that it reads the pinned private project's rows, not ROOT/godot.
            shared = pilot.read(game / pilot.DAMAGE_ROWS)
            next(row for row in shared['rows'] if row['id'] == 'w2a_B21_11')['label'] = 'private pin hit'
            pilot.write(game / pilot.DAMAGE_ROWS, shared)
            with patch.object(pilot, 'step', fake_bench), patch.object(pilot, 'verify',
                                                                       lambda path: pilot.read(pilot.sidecar(path))):
                pilot.capture(game, leg, pin, rig, iter([pilot.PILOTS['C']]), {code: asset})
                self.assertEqual(next(row for row in rows_seen if row['id'] == 'hit_B21_11')['label'], 'private pin hit')
                for moment in ('intact', 'hit', 'death'):
                    for cam in (26, 170):
                        frame = leg / 'bench' / f'moments/{moment}_{code}__c{cam}.png'
                        self.assertTrue(frame.is_file())
                        record = pilot.verify(frame)
                        self.assertEqual(record['stage'], 'pre-merge capture')
                        self.assertEqual(record['look_variant_proof']['asset'], asset)
                self.assertEqual(set(pilot.bench_pictures(leg, code, rig)), {26, 170})
                report_path = leg / 'bench' / 'bench.json'
                report = pilot.read(report_path)
                report['stills'] = [row for row in report['stills'] if row['id'] != 'death_B21_11']
                pilot.write(report_path, report)
                with self.assertRaisesRegex(ValueError, 'missing bench frames.*death_B21_11'):
                    pilot.checked_pictures(leg, code, rig, False, ('intact', 'hit', 'death'))

    def test_key_probe_stays_intact_at_camera_26(self):
        config = pilot.bench_rows(None, (pilot.PILOTS['G'],), rotated=True)
        self.assertEqual(config['cameras'], [26])
        self.assertEqual([row['id'] for row in config['rows']], ['intact_I15_11'])


if __name__ == '__main__':
    unittest.main(verbosity=2)
