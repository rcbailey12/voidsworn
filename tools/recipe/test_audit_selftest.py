"""Exercise both stage 4 scripts with small in-memory scenes and no Blender install."""
from contextlib import redirect_stdout
from io import StringIO
import json
from pathlib import Path
import runpy
import sys
from tempfile import TemporaryDirectory
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch
import warnings

HERE = Path(__file__).resolve().parent


class Mesh(dict):
    type = 'MESH'
    bound_box = [(0, 0, 0)]

    def __init__(self, **props):
        super().__init__(**props)
        self.matrix_world = self
        self.translation = SimpleNamespace(x=0, y=0)

    def __matmul__(self, point):
        return self.translation  # the only bound point is the local origin


class Scene(dict):
    def __init__(self, armed):
        guns = [['G', [0, 1, 0], [0, 1, 0]]] if armed else []
        super().__init__(r209_guns=json.dumps(guns), r209_game_ship='harrow' if armed else 'obj_transport',
                         r209_t_lines=[1], r209_l_line=[0, -1, 1])
        self.objects = [Mesh(role='hull'), Mesh(machine=1, grp='engine'), Mesh(machine=0, grp='plate')]


def geometry_audit(hull, parts, guns, t_lines, **kwargs):
    problems = ['aims into the ship' for name, aim, normal in guns if aim[1] * normal[1] < 0]
    across = [p for p in parts if p.translation.x in t_lines]
    return dict(problems=problems, crossing_break_lines=[p['grp'] for p in across if p['machine']],
                structure_across_seams=[p['grp'] for p in across if not p['machine']])


class AuditSelftest(unittest.TestCase):
    def setUp(self):
        tmp = TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.out = Path(tmp.name)
        self.check = Mock(return_value=dict(share=.05, short_area=.01, samples=10, clusters=[]))

    def execute(self, script, output, armed=True):
        context = SimpleNamespace(scene=Scene(armed))

        def reopen(filepath):
            context.scene = Scene(armed)

        bpy = SimpleNamespace(data=SimpleNamespace(filepath='test.blend'), context=context,
                              ops=SimpleNamespace(wm=SimpleNamespace(open_mainfile=reopen)))
        modules = dict(bpy=bpy, mathutils=SimpleNamespace(Vector=tuple), common=SimpleNamespace(),
                       plumbing=SimpleNamespace(audit=geometry_audit),
                       plate_ends=SimpleNamespace(check=self.check, LIMIT=.02))
        log = StringIO()
        run_script = runpy.run_path
        with (patch.dict(sys.modules, modules), patch.object(sys, 'path', sys.path.copy()),
              patch.object(sys, 'argv', ['blender', '--', str(output)]), redirect_stdout(log),
              patch.object(runpy, 'run_path', wraps=run_script) as clones,
              warnings.catch_warnings(), self.assertRaises(SystemExit) as exit_status):
            # Both Blender scripts use inline open() for their JSON reports.
            warnings.filterwarnings('ignore', r'unclosed file .*audit.*\.json', ResourceWarning)
            run_script(str(HERE / script), run_name='__main__')
        self.assertEqual(exit_status.exception.code, 0, log.getvalue())
        return log.getvalue(), clones.call_args_list

    def test_standalone_warns_without_failing(self):
        report = self.out / 'audit.json'
        log, _ = self.execute('audit.py', report)
        self.check.assert_called_once()
        self.assertIn('[audit] WARNING plate runs ending short: 5.00 percent', log)
        self.assertEqual(json.loads(report.read_text())['plate_ends']['share'], .05)

    def test_clones_keep_failure_checks_without_plate_scans(self):
        common = {'no_break_lines', 'empty_break_lines', 'bad_longitudinal', 'machine_across'}
        allowed = {'no_longitudinal', 'structure_across'}
        for armed, extra in [(True, {'into_ship', 'no_normals', 'one_normal_missing'}), (False, {'armed_no_guns'})]:
            folder = self.out / ('armed' if armed else 'objective')
            with self.subTest(armed=armed):
                log, clones = self.execute('audit_selftest.py', folder, armed)
                self.check.assert_not_called()
                expected = common | extra | allowed
                self.assertEqual(len(clones), len(expected))
                for call in clones:
                    self.assertIs(call.kwargs['init_globals']['AUDIT_SELFTEST'], True)
                for case in expected:
                    self.assertIn(f'ok   {case}:', log)
                    report = json.loads((folder / f'audit_{case}.json').read_text())
                    self.assertNotIn('plate_ends', report)
                    self.assertEqual(report['result'], 'PASS' if case in allowed else 'FAIL', case)


if __name__ == '__main__':
    unittest.main()
