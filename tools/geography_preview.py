#!/usr/bin/env python3
"""Export and draw finished regional geography, without creating a world save."""
import argparse
import json
from pathlib import Path
import re
import subprocess

import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt
from matplotlib.colors import LinearSegmentedColormap, Normalize
import numpy as np
from PIL import Image

from cluster import ROOT, godot

PAPER = '#f0ece1'
INK = '#203c48'
LAND = '#f6e2ad'
WATER = LinearSegmentedColormap.from_list('depth', ['#173340', '#214c5c', '#347585', '#80aaa2'])
DEPTH = Normalize(-1900, 0)
FAMILIES = {'drowned_highlands': 'Drowned highlands', 'volcanic_arc': 'Volcanic arc',
            'skerry_labyrinth': 'Skerry labyrinth', 'lagoon_province': 'Lagoon province'}
COMPOSITIONS = {'inner_sea': 'An open inner sea', 'twin_realms': 'Two island realms',
                'fading_frontier': 'A fading frontier', 'branching': 'Branching island groups'}


def field(directory, record):
    return np.fromfile(directory / record['depths'], dtype='<f4').reshape(record['size'][::-1])


def extent(record):
    x, y = np.array(record['origin']) - record['center']
    width, height = np.array(record['size']) * record['stride']
    return x, x + width, y, y + height


def ocean(ax, heights, bounds, land=None):
    ax.imshow(np.minimum(heights, 0), cmap=WATER, norm=DEPTH, extent=bounds, origin='lower',
              interpolation='bilinear', rasterized=True)
    if land is None:
        land = heights > 0
    rgba = np.zeros((*land.shape, 4), dtype=np.float32)
    rgba[:, :, :3] = matplotlib.colors.to_rgb(LAND)
    rgba[:, :, 3] = land
    ax.imshow(rgba, extent=bounds, origin='lower', interpolation='nearest', rasterized=True)
    ax.set(xlim=(-6400, 6400), ylim=(-6400, 6400), aspect='equal')
    ax.set_axis_off()
    ax.plot([-5600, -3600], [-5650, -5650], color=LAND, lw=2)
    ax.text(-5600, -5400, '2,000 tiles', fontsize=9, color=LAND)


def render(directory, compare=None):
    data = json.loads((directory / 'geography.json').read_text())
    records = data['archipelagos']
    columns = min(3, len(records))
    rows = (len(records) + columns - 1) // columns
    fig, axes = plt.subplots(rows, columns, figsize=(5.7 * columns, 6 * rows + 1.2),
                             facecolor=PAPER, squeeze=False)
    fig.subplots_adjust(top=.84, bottom=.07, left=.025, right=.975, hspace=.23, wspace=.07)
    fig.text(.025, .96, 'An ocean with distinct island regions', fontsize=26, weight='bold', color=INK)
    fig.text(.025, .925, 'Shared elevation shapes the islands, shelves, lagoons and channels', fontsize=14, color=INK)
    for ax, record in zip(axes.flat, records):
        ocean(ax, field(directory, record), extent(record))
        ax.set_title(COMPOSITIONS[record['composition']], loc='left', fontsize=16, color=INK, pad=28, weight='bold')
        ax.text(0, 1.02, f"{FAMILIES[record['family']]}  /  Seed {record['seed']}", transform=ax.transAxes,
                fontsize=11, color=INK)
        mean = record['land_cells'] / len(record['landforms'])
        ax.text(0, -.045, f"{len(record['landforms'])} landmasses  ·  {record['homes']} claimable islands  ·  Mean land {mean:,.0f} tiles",
                transform=ax.transAxes, fontsize=10, color=INK)
    for ax in list(axes.flat)[len(records):]:
        ax.set_axis_off()
    fig.text(.025, .022, f"Generator {data['generator']}  /  Finished terrain sampled every 16 tiles. Depth colours are diagnostic; game artwork is unchanged.",
             fontsize=11, color=INK)
    fig.savefig(directory / 'geography-gallery.png', dpi=150, facecolor=PAPER)
    plt.close(fig)
    home = next((r for r in records if r['seed'] == 12345), records[0])
    if compare:
        old = json.loads((compare / 'atlas.json').read_text())
        previous = next(a for a in old['archipelagos'] if a['id'] == '0:0')
        x, y, width, height = previous['cells']
        cx, cy = previous['center']
        bounds = (x - cx, x + width - cx, y - cy, y + height - cy)
        depth_size = previous['chunks'][2:]
        depths = -np.fromfile(compare / previous['depths'], dtype='<f4').reshape(depth_size[::-1])
        land = np.asarray(Image.open(compare / previous['land']).convert('RGBA'))[:, :, 3] > 0
        fig, axes = plt.subplots(1, 2, figsize=(13, 7.8), facecolor=PAPER)
        fig.subplots_adjust(left=.025, right=.975, top=.85, bottom=.1, wspace=.06)
        ocean(axes[0], depths, bounds, land)
        ocean(axes[1], field(directory, home), extent(home))
        for ax, title in zip(axes, ['Previous island pockets', 'Shared regional geography']):
            ax.set_title(title, loc='left', fontsize=18, color=INK, weight='bold', pad=15)
        fig.text(.025, .94, 'Starting archipelago: the same seed, a different landscape', fontsize=23, color=INK, weight='bold')
        fig.text(.025, .035, 'Seed 12345  /  Equal map scale. Land comes from finished terrain in both panels.', fontsize=12, color=INK)
        fig.savefig(directory / 'geography-comparison.png', dpi=160, facecolor=PAPER)
        plt.close(fig)
    print(f'GEOGRAPHY_CHART_RESULT: PASS; {directory}')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, default=ROOT / 'builds/geography')
    parser.add_argument('--seeds', nargs='+', type=int)
    parser.add_argument('--render-only', action='store_true')
    parser.add_argument('--compare', type=Path)
    args = parser.parse_args()
    directory = args.output.resolve()
    directory.mkdir(parents=True, exist_ok=True)
    if not args.render_only:
        result = subprocess.run([godot(), '--headless', '--path', str(ROOT), '--script', 'tools/preview/geography_preview.gd', '--',
                                 str(directory), *map(str, args.seeds or [])], cwd=ROOT, text=True,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=1200)
        print(result.stdout, end='')
        if result.returncode or re.search(r'SCRIPT ERROR:|^ERROR:', result.stdout, re.M):
            raise RuntimeError('Godot geography export failed; charts were not rendered')
    render(directory, args.compare)


if __name__ == '__main__':
    main()
