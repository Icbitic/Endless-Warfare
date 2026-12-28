#!/usr/bin/env python3
"""Exercise validator suite selection and retained diagnostics without launching engines."""
from contextlib import redirect_stdout, redirect_stderr
import io
import json
from pathlib import Path
from types import SimpleNamespace
import tempfile
import unittest
from unittest.mock import patch
import validate


class ValidatorTest(unittest.TestCase):
    def run_cli(self, arguments, failing=''):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            suites = root / 'suites.json'
            suites.write_text(json.dumps({'headless': ['shared_test'], 'external': {},
                'visual': [{'name': name, 'resolution': '64x64', 'timeout_seconds': 10}
                           for name in ('shared_test', 'other_test')], 'visual_smoke': ['shared_test']}))
            calls = []
            def run(command, **kwargs):
                calls.append(command)
                output = f'call {len(calls)}\n'
                if failing and any(failing in str(value) for value in command):
                    output += 'SCRIPT ERROR: injected failure\n'
                return SimpleNamespace(stdout=output, returncode=0)
            with patch.object(validate, 'ROOT', root), patch.object(validate, 'SUITES', suites), \
                 patch.object(validate, 'godot', return_value='/mock/godot'), \
                 patch.object(validate.subprocess, 'run', side_effect=run), \
                 patch('sys.argv', ['validate.py'] + arguments), redirect_stdout(io.StringIO()), redirect_stderr(io.StringIO()):
                status = validate.main()
            report = json.loads(next(root.glob('builds/validation/*/report.json')).read_text())
            logs = {row['log']: (root / row['log']).read_text() for row in report}
            return status, calls, report, logs

    def test_ci_build_runs_without_graphics(self):
        status, calls, report, _ = self.run_cli(['--build'])
        self.assertEqual(status, 0)
        self.assertIn('headless', {row['suite'] for row in report})
        self.assertNotIn('visual', {row['suite'] for row in report})
        for command in calls:
            if command[0] == '/mock/godot':
                self.assertIn('--headless', command)

    def test_local_smoke_is_graphical_and_uses_the_registry(self):
        status, calls, report, _ = self.run_cli(['--visual-smoke'])
        self.assertEqual(status, 0)
        visuals = [row['name'] for row in report if row['suite'] == 'visual']
        self.assertEqual(visuals, ['shared_test'])
        self.assertFalse(any(row['suite'] == 'headless' for row in report))
        self.assertFalse(any('test_cluster.py' in str(command) for command in calls))
        selected = next(command for command in calls if 'res://tests/shared_test.gd' in command)
        self.assertNotIn('--headless', selected)

    def test_selects_bundle_for_hidden_rendering_only_on_macos(self):
        binary = '/Applications/Godot.app/Contents/MacOS/Godot'
        with patch.object(validate.sys, 'platform', 'darwin'):
            self.assertTrue(validate.macos_render.is_bundle(binary))
            self.assertFalse(validate.macos_render.is_bundle('/tmp/local/godot'))
        with patch.object(validate.sys, 'platform', 'linux'):
            self.assertFalse(validate.macos_render.is_bundle(binary))

    def test_hidden_launcher_keeps_the_real_project_and_user_arguments_intact(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory)
            command = ['/Applications/Godot.app/Contents/MacOS/Godot', '--path', '/source',
                       '--minimized', '--script', 'res://tools/preview/world.gd', '--', '18781']
            argv = validate.macos_render.launch(command, home, home/'out', home/'err')
            self.assertEqual(command[2:4], ['/source', '--minimized'])
            self.assertEqual(argv[argv.index('--path') + 1], str(home / 'render'))
            self.assertNotIn('--minimized', argv)
            self.assertEqual(argv[-2:], ['--', '18781'])
            self.assertEqual(argv[argv.index('--audio-driver') + 1], 'Dummy')

    def test_background_renderer_requires_clean_window_and_a_pass(self):
        check = 'EW_CHECK current=0 active=0 activations=0 keys=0 exposures=0'
        lines = ['EW_TEST_WINDOW alpha=0 before_order=1, initial_visible=0', check,
                 'EW_HIDDEN visible=0 focus=0 alpha=0.0', 'SHADOW_RESULT: PASS',
                 'EW_DONE visible=0 focus=0 alpha=0.0', check]
        log = '\n'.join(lines)
        self.assertTrue(validate.macos_render.quiet_run(log))
        self.assertTrue(validate.macos_render.reported_success(log))
        for marker in ('current', 'active', 'activations', 'keys', 'exposures'):
            self.assertFalse(validate.macos_render.quiet_run(log.replace(marker+'=0', marker+'=1', 1)))
        self.assertFalse(validate.macos_render.quiet_run('\n'.join(lines[:-2])))
        self.assertFalse(validate.macos_render.reported_success(log.replace('PASS', 'FAIL')))
        self.assertFalse(validate.macos_render.reported_success(check))

    def test_headless_and_visual_retain_distinct_logs_for_a_shared_test(self):
        status, _, report, logs = self.run_cli(['--visual', '--skip-cluster'])
        shared = [row for row in report if row['name'] == 'shared_test']
        self.assertEqual(status, 0)
        self.assertEqual({row['suite'] for row in shared}, {'headless', 'visual'})
        self.assertEqual(len({row['log'] for row in shared}), 2)
        self.assertNotEqual(logs[shared[0]['log']], logs[shared[1]['log']])

    def test_engine_script_errors_fail_even_with_zero_process_exit(self):
        status, _, report, _ = self.run_cli(['--visual-only'], failing='shared_test.gd')
        self.assertEqual(status, 1)
        self.assertFalse(next(row['passed'] for row in report if row['name'] == 'shared_test'))
        self.assertTrue(next(row['passed'] for row in report if row['name'] == 'other_test'))


if __name__ == '__main__':
    unittest.main()
