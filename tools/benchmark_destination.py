#!/usr/bin/env python3
"""Measure cold distant travel with private SQL, real networking and Godot rendering."""
import argparse
import json
from pathlib import Path
import subprocess

import macos_render
from cluster import Cluster, ROOT, free_port, godot


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, required=True)
    parser.add_argument('--pause-ms', type=int, default=333)
    parser.add_argument('--target', type=int, nargs=2, metavar=('X', 'Y'), help='Override the default cold destination on seed 99')
    parser.add_argument('--headless', action='store_true', help='Measure streaming and mesh preparation without drawing')
    parser.add_argument('--noon', action='store_true', help='Freeze the sun at local noon on day 24 at the destination')
    parser.add_argument('--via', type=int, nargs=2, metavar=('X', 'Y'), help='Visit another cold location en route')
    parser.add_argument('--via-ms', type=int, default=2050, help='Dwell time at the intermediate location')
    parser.add_argument('--no-prefetch', action='store_true', help='Ablate destination prefetch while retaining the same renderer')
    parser.add_argument('--reference', type=Path, help='Measure the first frame identical to a settled native reference PNG')
    args = parser.parse_args()
    output = args.output.resolve()
    if (output / 'cluster').exists():
        parser.error('use a new output directory so the private world and caches start cold')
    if not 0 <= args.pause_ms <= 10000:
        parser.error('--pause-ms must be between 0 and 10000')
    if not 0 <= args.via_ms <= 60000:
        parser.error('--via-ms must be between 0 and 60000')
    if args.headless and args.reference:
        parser.error('--reference requires a graphics device')
    if args.reference and not args.reference.is_file():
        parser.error('--reference must point to an existing PNG')
    output.mkdir(parents=True, exist_ok=True)
    destination = output / 'destination.json'
    if args.target:
        target = args.target
        destination.write_text(json.dumps({'target': target, 'seed': 99}) + '\n')
    else:
        subprocess.run([godot(), '--headless', '--path', str(ROOT), '--script',
                        'res://tools/benchmarks/select_destination.gd', '--', str(destination)],
                       cwd=ROOT, check=True, timeout=90)
        target = json.loads(destination.read_text())['target']
    via = [*map(str, args.via), str(args.via_ms)] if args.via else []
    with Cluster(output / 'cluster', hosts=1, port=free_port(), workers=2, seed=99) as cluster:
        command = [godot(), '--path', str(ROOT), '--headless' if args.headless else '--minimized', '--resolution',
                   '1280x800', '--script', 'res://tools/benchmarks/benchmark_destination.gd',
                   '--', str(cluster.port), str(output), *map(str, target), str(args.pause_ms),
                   '1' if args.no_prefetch else '0', str(args.reference.resolve()) if args.reference else '',
                   '1' if args.noon else '0', *via]
        if not args.headless and macos_render.is_bundle(command[0]):
            result = macos_render.run(ROOT, command, 180)
        else:
            result = subprocess.run(command, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                    text=True, timeout=180)
        text = result.stdout
        (output / 'client.log').write_text(text)
        if result.returncode or 'SCRIPT ERROR:' in text or '\nERROR:' in text:
            raise RuntimeError(text[-6000:])
    report = json.loads((output / 'timing.json').read_text())
    print(json.dumps({key: report[key] for key in ('terrain_ms', 'detail_ms', 'exact_visible_pixels_ms', 'settled_ms', 'failures')}, indent=2))


if __name__ == '__main__':
    main()
