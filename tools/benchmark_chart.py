#!/usr/bin/env python3
"""Pan and zoom the rendered chart against a private seed 18 simulation."""
import argparse
import json
from pathlib import Path
import subprocess
import tempfile

import macos_render
from cluster import Cluster, ROOT, free_port, godot


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, required=True,
                        help='Use a fresh directory for a cold survey. Reuse it for warm chart pages.')
    parser.add_argument('--fps', type=int, default=120, help='Frame rate limit, 0 for uncapped')
    parser.add_argument('--fast-pan', action='store_true',
                        help='Stress close nautical surveys with a high-speed reversal')
    parser.add_argument('--resolution', default='1600x1000', help='Requested window size in pixels')
    args = parser.parse_args()
    if args.fps < 0:
        parser.error('--fps must be nonnegative')
    output = args.output.resolve()
    pages = output / 'pages'
    pages.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='ew-chart-') as work, Cluster(
        Path(work) / 'cluster', hosts=1, port=free_port(), workers=2, seed=18
    ) as cluster:
        command = [godot(), '--path', str(ROOT), '--minimized', '--resolution', args.resolution,
                   '--script', 'res://tools/benchmarks/benchmark_chart.gd', '--',
                   str(cluster.port), str(output), str(pages), str(args.fps)]
        if args.fast_pan:
            command.append('fast-pan')
        if macos_render.is_bundle(command[0]):
            result = macos_render.run(ROOT, command, 240)
        else:
            result = subprocess.run(command, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                    text=True, timeout=240)
        (output / 'client.log').write_text(result.stdout)
        if result.returncode or 'CHART_RESULT PASS' not in result.stdout or 'ERROR:' in result.stdout:
            raise RuntimeError(result.stdout[-3500:])
    report = json.loads((output / 'chart.json').read_text())
    print(f"{report['adapter']}, {report['size']}, survey ready in {report['ready_ms']} ms")
    for s in report['samples']:
        print(f"{s['route']:<20} {s['fps']:6.1f} fps, p99 {s['p99_ms']:5.2f} ms, "
              f"{s['over_budget']}/{s['frames']} over 16.67 ms, {s['uncovered']} uncovered, "
              f"{s['lost_detail']} lost detail")


if __name__ == '__main__':
    main()
