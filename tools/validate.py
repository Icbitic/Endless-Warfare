#!/usr/bin/env python3
"""Validate native, cluster, geography, controls and optional rendered pixels."""
import argparse
import re
import subprocess
import sys
from pathlib import Path
from cluster import ROOT, godot

ERROR = re.compile(r'SCRIPT ERROR:|^ERROR:|^[A-Z_]+_RESULT: FAIL|^FAIL(?:ED|URE)?\b', re.M)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--visual', action='store_true')
    parser.add_argument('--skip-cluster', action='store_true')
    parser.add_argument('--build', action='store_true')
    parser.add_argument('--tests', nargs='+', help='Run selected GDScript tests instead of the complete core list')
    parser.add_argument('--visual-tests', nargs='+', help='Run selected visual tests with --visual')
    args = parser.parse_args()
    logs = ROOT / 'builds/validation'
    logs.mkdir(parents=True, exist_ok=True)

    def run(name, command, timeout=240):
        result = subprocess.run(command, cwd=ROOT, text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=timeout)
        (logs / (name+'.log')).write_text(result.stdout)
        if result.returncode or ERROR.search(result.stdout):
            raise RuntimeError(name+' failed:\n'+result.stdout[-16000:])
        print('PASS', name, flush=True)

    run("protocol-contract", [sys.executable, "tools/generate_protocol.py", "--check"])
    run('local-map-management', [sys.executable, 'tools/test_local_map.py'])
    if args.build:
        run('native-build', [sys.executable, 'tools/build_native.py'], timeout=600)
    run('native-unit', ['ctest', '--test-dir', 'builds/native/cmake', '--output-on-failure'])
    run('import', [godot(), '--headless', '--editor', '--path', str(ROOT), '--import', '--quit'])
    run('asset-preservation', [godot(), '--headless', '--path', str(ROOT), '--script', 'tools/remove_baked_shadows.gd', '--', '--check'])
    run('editor-launch-arguments', [godot(), '--headless', '--path', str(ROOT), '--script', 'tests/editor_launcher_test.gd', '--', '--unit-only'])
    for name in args.tests or ['check_resources', 'core_test', 'generation_cache_test', 'generation_budget_test', 'protocol_test', 'server_requests_test', 'generation_property_test', 'world_region_sweep_test', 'world_regions_test', 'terrain_service_test', 'generation_test', 'geography_test', 'islet_test', 'infinite_ocean_test', 'bathymetry_test', 'soil_test', 'vegetation_test', 'beaches_test', 'shore_profile_test', 'camera_test', 'desktop_controls_test', 'renderer_test', 'seabed_test', 'water_test', 'cloud_geometry_test', 'domain_test', 'domain_planning_test', 'home_planning_test']:
        run(name, [godot(), '--headless', '--path', str(ROOT), '--script', 'tests/'+name+'.gd'])
    if not args.skip_cluster:
        run('editor-launcher', [godot(), '--headless', '--path', str(ROOT), '--script', 'tests/editor_launcher_test.gd'])
        run('editor-supervisor', [sys.executable, 'tools/test_editor_cluster.py'])
        run('cluster-upgrade', [sys.executable, 'tools/test_cluster_upgrade.py'])
        run('cluster-tls', [sys.executable, 'tools/test_cluster.py', '--tls'])
    if args.visual:
        for name, size in [('terrain_render_test','1040x1040'), ('beach_render_test','1048x1048'), ('mud_render_test','600x600'), ('environment_animation_test','600x600'), ('foliage_lighting_test','600x600'), ('object_shadow_test','600x600'), ('dead_tree_shadow_test','600x600'), ('shrub_zoom_test','600x600'), ('cloud_scale_test','768x576'), ('cloud_render_test','600x600'), ('camera_render_test','1280x800'), ('ocean_render_test','1024x768'), ('water_render_test','960x672')]:
            if args.visual_tests and name not in args.visual_tests:
                continue
            images = logs / name
            images.mkdir(exist_ok=True)
            run(name, [godot(), '--path', str(ROOT), '--resolution', size, '--script', 'tests/'+name+'.gd', '--', str(images)])
    print('VALIDATION_RESULT: PASS', flush=True)


if __name__ == '__main__':
    main()
