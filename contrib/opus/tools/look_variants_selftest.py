"""Refs #2956. Exercise the private pilot route without using the GPU."""

from contextlib import redirect_stdout
from io import StringIO
import math
from pathlib import Path
import shutil
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[3]
SCRIPT = ROOT / 'contrib/opus/pc/look_variants/pilot.py'
sys.path.insert(0, str(SCRIPT.parent))
import pilot


class LookVariantsTest(unittest.TestCase):
    def dry_run_cli(self, leg, pin, *args):
        # Hosted standing checks run on a synthetic merge with no origin tracking
        # refs. Exercise the CLI and publication check using a fetched-pin fixture.
        shared = (ROOT / 'godot' / pilot.DAMAGE_ROWS).read_text(encoding='utf-8')
        output = StringIO()
        with patch.object(pilot, 'git', side_effect=[pin, 'refs/remotes/origin/codex/issue-2956', shared]) as git:
            with patch.object(sys, 'argv', [str(SCRIPT), 'dry-run', str(leg), *args]), redirect_stdout(output):
                pilot.main()
        ref = args[-1] if args else 'HEAD'
        self.assertEqual(git.call_args_list[0].args,
                         ('rev-parse', '--verify', '--end-of-options', f'{ref}^{{commit}}'))
        self.assertEqual(git.call_args_list[1].args,
                         ('for-each-ref', f'--contains={pin}', '--count=1', 'refs/remotes/origin/'))
        self.assertEqual(git.call_args_list[2].args, ('show', f'{pin}:godot/{pilot.DAMAGE_ROWS.as_posix()}'))
        return output.getvalue()

    def test_dry_run_lists_six_frames_per_hull(self):
        with TemporaryDirectory(prefix='look-2956-') as tmp:
            leg = Path(tmp)
            pin = 'a' * 40
            output = self.dry_run_cli(leg, pin)
            names = [f'bench/moments/{moment}_{code}__c{cam}.png'
                     for moment in ('intact', 'hit', 'death') for code in ('B21_11', 'I15_11') for cam in (26, 170)]
            self.assertCountEqual(pilot.read(leg / 'frames.json'), names)
            self.assertCountEqual(output.splitlines()[1:], names)
            self.assertFalse((leg / 'bench').exists())
            config = pilot.read(leg / 'rows.json')
            self.assertIn(pin, output.splitlines()[0])
            self.assertEqual(config['rendered_game_commit'], pin)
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
        recipe_pin = 'b' * 40
        x, y, z = pilot.KEY_R545
        rig = dict(rendered_game_commit=pin, bench_sha256='test bench', battle_grade=True,
                   lighting_commit=pilot.R545, layer_split='all')
        code = 'B21_11'
        asset = {'stage': 'variant bake, not installed'}
        rows_seen = []

        def fake_bench(_log, _seconds, _godot, *args, env):
            self.assertEqual(env['PICTURE_PREVIEW_ASSET'], '1')
            self.assertEqual(env['VS_LAYER_SPLIT'], 'all')
            self.assertEqual(env['PICTURE_SOURCE_REPO'], str(game))
            self.assertEqual(args[args.index('--commit') + 1], pin)
            self.assertIn('--battle-grade', args)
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
                                                  wounds_v2=True, battle_grade=True, key_yaw=0,
                                                  layer_split=sorted(pilot.COHESION_LAYERS),
                                                  key_direction=[v / math.hypot(x, y, z) for v in (x, y, z)]))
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
                control = leg.parent / 'Today'
                pilot.capture(game, control, recipe_pin, rig, (pilot.PILOTS['C'],), {code: {'installed': True}})
                pilot.capture(game, leg, recipe_pin, rig, iter([pilot.PILOTS['C']]), {code: asset})
                self.assertEqual(next(row for row in rows_seen if row['id'] == 'hit_B21_11')['label'], 'private pin hit')
                for moment in ('intact', 'hit', 'death'):
                    for cam in (26, 170):
                        frame = leg / 'bench' / f'moments/{moment}_{code}__c{cam}.png'
                        self.assertTrue(frame.is_file())
                        record = pilot.verify(frame)
                        self.assertEqual(record['stage'], 'pre-merge capture')
                        self.assertEqual(record['look_variant_proof']['asset'], asset)
                        self.assertEqual(record['look_variant_proof']['rendered_game_commit'], pin)
                        self.assertEqual(record['look_variant_proof']['recipe_commit'], recipe_pin)
                        installed = pilot.verify(control / frame.relative_to(leg))
                        self.assertEqual(installed['stage'], 'pre-merge capture')
                        self.assertEqual(installed['look_variant_proof']['rendered_game_commit'], pin)
                self.assertEqual(set(pilot.bench_pictures(leg, code, rig)), {26, 170})
                report_path = leg / 'bench' / 'bench.json'
                report = pilot.read(report_path)
                report['stills'] = [row for row in report['stills'] if row['id'] != 'death_B21_11']
                pilot.write(report_path, report)
                with self.assertRaisesRegex(ValueError, 'missing bench frames.*death_B21_11'):
                    pilot.checked_pictures(leg, code, rig, False, ('intact', 'hit', 'death'))
                report['layer_split'] = []
                pilot.write(report_path, report)
                with self.assertRaisesRegex(ValueError, 'did not enable the shared damage layers'):
                    pilot.bench_report(leg, rig)

    def test_key_probe_stays_intact_at_camera_26(self):
        config = pilot.capture_rows((pilot.PILOTS['G'],), (26,))
        self.assertEqual(config['cameras'], [26])
        self.assertEqual([row['id'] for row in config['rows']], ['intact_I15_11'])

    def test_dry_run_uses_explicit_fetched_pin(self):
        with TemporaryDirectory(prefix='look-2956-') as tmp:
            leg = Path(tmp)
            pin = 'b' * 40
            self.dry_run_cli(leg, pin, '--game-pin', pin)
            self.assertEqual(pilot.read(leg / 'rows.json')['rendered_game_commit'], pin)

    def test_rejects_unpublished_game_pin(self):
        with patch.object(pilot, 'git', side_effect=['a' * 40, '']):
            with self.assertRaisesRegex(ValueError, 'not in fetched origin history'):
                pilot.moments_game_pin()

    def test_moments_bench_applies_r545_probe_without_replacing_game_code(self):
        pin = 'c' * 40
        source = (ROOT / 'godot/bench/look_bench.gd').read_text(encoding='utf-8')
        with TemporaryDirectory(prefix='look-2956-') as tmp:
            game = Path(tmp)
            bench = game / 'bench' / 'look_bench.gd'
            bench.parent.mkdir()
            bench.write_text(source, encoding='utf-8')
            rig = pilot.capture_bench(game, pin, moments=True)
            self.assertEqual(bench.read_text(encoding='utf-8').replace(pilot.KEY_PROBE, ''), source)
            self.assertEqual(rig['lighting_commit'], pilot.R545)
            self.assertEqual(rig['rendered_game_commit'], pin)
            self.assertTrue(rig['battle_grade'])


if __name__ == '__main__':
    unittest.main(verbosity=2)
