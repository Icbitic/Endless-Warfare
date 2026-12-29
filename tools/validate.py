#!/usr/bin/env python3
"""Run registered correctness checks and optional native-renderer regressions."""
import argparse
from datetime import datetime, timezone
import os
from pathlib import Path
import json
import re
import subprocess
import sys
import time

from cluster import ROOT, godot
import macos_render

ERROR = re.compile(r'SCRIPT ERROR:|^ERROR:|^[A-Z_]+_RESULT: FAIL|^FAIL(?:ED|URE)?\b', re.M)
SUITES = ROOT / 'tests/suites.json'


def main() -> int:
    suites = json.loads(SUITES.read_text())
    visual_names = [test['name'] for test in suites['visual']]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--visual-smoke', action='store_true', help='Run the short local graphics suite')
    parser.add_argument('--visual', action='store_true', help='Also run the visual suite in a graphical session')
    parser.add_argument('--visual-only', action='store_true', help='Run visual tests after repository and import checks')
    parser.add_argument('--skip-cluster', action='store_true', help='Skip PostgreSQL/network integration tests')
    parser.add_argument('--build', action='store_true', help='Build the required native extension first')
    parser.add_argument('--tests', nargs='+', choices=suites['headless'])
    parser.add_argument('--visual-tests', nargs='+', choices=visual_names)
    parser.add_argument('--list', action='store_true', help='List registered tests without running them')
    args = parser.parse_args()
    if args.visual_smoke:
        args.visual_only = True
        args.visual_tests = suites['visual_smoke']
    if args.visual_tests and not (args.visual or args.visual_only):
        parser.error('--visual-tests requires --visual or --visual-only')
    if args.list:
        print(json.dumps(suites, indent=2))
        return 0
    run_id = datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%S') + '-' + str(os.getpid())
    logs = ROOT / 'builds/validation' / run_id
    logs.mkdir(parents=True, exist_ok=True)
    results = []

    def run(name, command, timeout=240, suite='checks'):
        started = time.monotonic()
        try:
            if suite == 'visual' and macos_render.is_bundle(command[0]):
                result = macos_render.run(ROOT, command, timeout)
            else:
                result = subprocess.run(command, cwd=ROOT, text=True, stdout=subprocess.PIPE,
                                        stderr=subprocess.STDOUT, timeout=timeout)
            output = result.stdout
            passed = result.returncode == 0 and not ERROR.search(output)
            returncode = result.returncode
        except subprocess.CalledProcessError as error:
            output, passed, returncode = str(error), False, error.returncode
        except subprocess.TimeoutExpired as error:
            output = error.stdout or b''
            if isinstance(output, bytes):
                output = output.decode('utf-8', errors='replace')
            output += f'\nERROR: {name} exceeded {timeout} seconds\n'
            passed, returncode = False, -1
        log_dir = logs / suite
        log_dir.mkdir(exist_ok=True)
        log_path = log_dir / (name + '.log')
        log_path.write_text(output)
        elapsed = round(time.monotonic() - started, 3)
        results.append({'name': name, 'suite': suite, 'passed': bool(passed), 'seconds': elapsed,
                        'returncode': returncode, 'log': str(log_path.relative_to(ROOT))})
        (logs / 'report.json').write_text(json.dumps(results, indent=2) + '\n')
        print(f'{"PASS" if passed else "FAIL"} {name} ({elapsed:.2f}s)', flush=True)
        if not passed:
            print(output[-2000:], flush=True)
        return passed

    if not run('repository', [sys.executable, 'tools/check_repository.py']):
        return 1
    run('repository-check-tests', [sys.executable, 'tools/test_repository_check.py'])
    if args.build and not run('native-build', [sys.executable, 'tools/build_native.py'], timeout=600):
        return 1
    if not run('import', [godot(), '--headless', '--editor', '--path', str(ROOT), '--import', '--quit']):
        return 1
    if not run('art-exports', [sys.executable, 'tools/export_art.py', '--check']):
        return 1
    if not args.visual_only:
        run('protocol-contract', [sys.executable, 'tools/generate_protocol.py', '--check'])
        run('content-contract', [sys.executable, 'tools/generate_content.py', '--check'])
        run('content-compiler', [sys.executable, 'tools/test_content_compiler.py'])
        run('local-map-management', [sys.executable, 'tools/test_local_map.py'])
        run('native-unit', ['cargo', 'test', '--locked', '--workspace', '-j2', '--', '--test-threads=2'])
        run('art-registry', [sys.executable, 'tools/test_art_export.py'])
        run('editor-launch-arguments', [godot(), '--headless', '--path', str(ROOT), '--script',
                                       'res://tests/editor_launcher_test.gd', '--', '--unit-only'])
        for name in args.tests or suites['headless']:
            run(name, [godot(), '--headless', '--path', str(ROOT), '--script', 'res://tests/' + name + '.gd'],
                suite='headless')
        if not args.skip_cluster:
            run('editor-launcher', [godot(), '--headless', '--path', str(ROOT), '--script', 'tests/editor_launcher_test.gd'])
            run('editor-supervisor', [sys.executable, 'tools/test_editor_cluster.py'])
            run('cluster-upgrade', [sys.executable, 'tools/test_cluster_upgrade.py'])
            run('cluster-tls', [sys.executable, 'tools/test_cluster.py', '--tls'])
    if args.visual or args.visual_only:
        for test in suites['visual']:
            name = test['name']
            if args.visual_tests and name not in args.visual_tests:
                continue
            images = logs / name
            images.mkdir(exist_ok=True)
            run(name, [godot(), '--path', str(ROOT), '--minimized', '--resolution', test['resolution'],
                       '--script', 'res://tests/' + name + '.gd', '--', str(images)], test['timeout_seconds'],
                suite='visual')
    failures = [result['name'] for result in results if not result['passed']]
    print(f'VALIDATION_RESULT: {"FAIL" if failures else "PASS"}; {len(results)} checks; failures={failures}', flush=True)
    return int(bool(failures))


if __name__ == '__main__':
    sys.exit(main())
