#!/usr/bin/env python3
"""Render the production domain partition without starting servers or saving a world.

Requires numpy, Pillow and matplotlib. Outputs a wide ocean chart, an archipelago
detail and the sampled ownership data under builds/domain-map by default.
"""
from __future__ import annotations

import argparse
import colorsys
import hashlib
import json
from pathlib import Path
import re
import subprocess

import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt
from matplotlib.collections import LineCollection
from matplotlib.font_manager import FontProperties
from matplotlib.patches import Patch, Rectangle
from matplotlib.ticker import FuncFormatter, MultipleLocator
import numpy as np
from PIL import Image, ImageFilter

from cluster import ROOT, godot

PAPER = '#f3f0e8'
INK = '#1f3844'
LAND = '#ffe4ae'
COAST = '#263e43'
OCEAN_COLORS = ['#244855', '#264b58', '#284e5b', '#2a505d', '#254a57']


def territory_color(domain: str):
    digest = hashlib.sha256(domain.encode()).digest()
    return colorsys.hls_to_rgb(digest[0] / 256, .57 + digest[1] / 255 * .08, .30)


def chart_style():
    font = Path('/System/Library/Fonts/Avenir Next.ttc')
    if font.exists():
        from matplotlib import font_manager
        font_manager.fontManager.addfont(font)
        plt.rcParams['font.family'] = FontProperties(fname=str(font)).get_name()
    plt.rcParams.update({'text.color': INK, 'axes.labelcolor': INK,
                         'xtick.color': '#526770', 'ytick.color': '#526770',
                         'font.size': 11, 'savefig.facecolor': PAPER})


def read_owners(directory, arch):
    rgb = np.asarray(Image.open(directory / arch['owners']), dtype=np.int32)
    return rgb[:, :, 0] + (rgb[:, :, 1] << 8)


def partition_grid(directory, data, area):
    chunk = data['chunk_size']
    x, y, w, h = area
    first = np.floor_divide([x, y], chunk)
    last = np.ceil(np.array([x + w, y + h]) / chunk).astype(int)
    xs = np.arange(first[0], last[0])
    ys = np.arange(first[1], last[1])
    bx = xs // data['ocean_domain_chunks']
    by = ys // data['ocean_domain_chunks']
    stride = int(bx.max() - bx.min() + 1)
    labels = ((by[:, None] - by.min()) * stride + bx[None, :] - bx.min()).astype(np.int32)
    ocean_limit = int(labels.max()) + 1
    palette = [matplotlib.colors.to_rgb(OCEAN_COLORS[i % len(OCEAN_COLORS)]) for i in range(ocean_limit)]
    island_ids = {}
    for arch in data['archipelagos']:
        offset = len(palette) - 1
        for island in arch['islands']:
            code = offset + island['code']
            palette.append(territory_color('island:' + island['id']))
            island_ids[code] = island['id']
        owners = read_owners(directory, arch)
        ax, ay, aw, ah = arch['chunks']
        left, top = max(ax, first[0]), max(ay, first[1])
        right, bottom = min(ax + aw, last[0]), min(ay + ah, last[1])
        if right <= left or bottom <= top:
            continue
        source = owners[top - ay:bottom - ay, left - ax:right - ax]
        dest = labels[top - first[1]:bottom - first[1], left - first[0]:right - first[0]]
        dest[source > 0] = source[source > 0] + offset
    rgb = np.asarray(palette)[labels]
    extent = (first[0] * chunk, last[0] * chunk, last[1] * chunk, first[1] * chunk)
    return labels, rgb, extent, ocean_limit, island_ids


def boundaries(labels, extent, chunk, ocean_limit):
    """Draw exact chunk edges as thin lines, independently of chart resolution."""
    x0, _, _, y0 = extent
    segments = []
    island_segments = []
    for vertical in (True, False):
        a, b = (labels[:, :-1], labels[:, 1:]) if vertical else (labels[:-1, :], labels[1:, :])
        rows, cols = np.nonzero(a != b)
        is_island = (a[rows, cols] >= ocean_limit) | (b[rows, cols] >= ocean_limit)
        if vertical:
            start = np.column_stack((x0 + (cols + 1) * chunk, y0 + rows * chunk))
            end = start + [0, chunk]
        else:
            start = np.column_stack((x0 + cols * chunk, y0 + (rows + 1) * chunk))
            end = start + [chunk, 0]
        edges = np.stack((start, end), axis=1)
        segments.extend(edges[~is_island])
        island_segments.extend(edges[is_island])
    return segments, island_segments


def base_map(ax, directory, data, area, detail=False):
    labels, rgb, extent, ocean_limit, island_ids = partition_grid(directory, data, area)
    ax.imshow(rgb, extent=extent, interpolation='nearest', aspect='equal')
    regular, islands = boundaries(labels, extent, data['chunk_size'], ocean_limit)
    ax.add_collection(LineCollection(regular, colors='#77949b', alpha=.30, linewidths=.32))
    ax.add_collection(LineCollection(islands, colors='#152e3a', alpha=.68,
                                    linewidths=.55 if detail else .32))
    x, y, w, h = area
    for arch in data['archipelagos']:
        cx, cy, cw, ch = arch['cells']
        if cx >= x + w or cy >= y + h or cx + cw <= x or cy + ch <= y:
            continue
        alpha = Image.open(directory / arch['land']).getchannel('A')
        if detail:
            expanded = alpha.filter(ImageFilter.MaxFilter(3))
            outline = Image.new('RGBA', alpha.size, COAST)
            outline.putalpha(expanded)
            ax.imshow(outline, extent=(cx, cx + cw, cy + ch, cy), interpolation='nearest')
        land = Image.new('RGBA', alpha.size, LAND)
        # Max pooling keeps true subpixel islets visible in the wide chart.
        # This changes their screen footprint only, never their coordinates.
        if not detail:
            alpha = alpha.filter(ImageFilter.MaxFilter(3))
        land.putalpha(alpha)
        ax.imshow(land, extent=(cx, cx + cw, cy + ch, cy), interpolation='nearest')
    ax.set(xlim=(x, x + w), ylim=(y + h, y), xlabel='World X (tiles)', ylabel='World Y (tiles)')
    ax.xaxis.set_major_formatter(FuncFormatter(lambda value, _: f'{value:,.0f}'))
    ax.yaxis.set_major_formatter(FuncFormatter(lambda value, _: f'{value:,.0f}'))
    ax.tick_params(labelsize=9, length=3, pad=7)
    for spine in ax.spines.values():
        spine.set_color('#819299')
        spine.set_linewidth(.7)
    visible = set(int(value) for value in np.unique(labels))
    return {'island_domains': sum(value >= ocean_limit for value in visible),
            'ocean_domains': sum(value < ocean_limit for value in visible),
            'sampled_chunks': int(labels.size)}


def scale_bar(ax, area, length):
    x, y, w, h = area
    sx, sy = x + w * .035, y + h * .94
    ax.plot([sx, sx + length], [sy, sy], color=PAPER, linewidth=2.5, solid_capstyle='butt')
    for px in [sx, sx + length]:
        ax.plot([px, px], [sy - h * .006, sy + h * .006], color=PAPER, linewidth=1)
    ax.text(sx, sy - h * .018, f'{length:,} tiles', color=PAPER, fontsize=10,
            bbox={'facecolor': '#203e4b', 'edgecolor': 'none', 'alpha': .85, 'pad': 3})


def legend(fig, y):
    fig.legend(handles=[Patch(facecolor=LAND, edgecolor=COAST, label='Land silhouette (elevation)'),
                        Patch(facecolor='#a3bb9c', edgecolor=INK, label='Island domain + nearby water'),
                        Patch(facecolor=OCEAN_COLORS[0], edgecolor='#77949b', label='Far-ocean domain')],
               loc='lower left', bbox_to_anchor=(.065, y), ncol=3,
               frameon=False, fontsize=11, handlelength=1.6, columnspacing=2)


def render_depth(directory, data, arch, area):
    """Show the actual smoothed field beside the resulting ownership."""
    fig, axes = plt.subplots(1, 2, figsize=(16, 9), facecolor=PAPER)
    fig.subplots_adjust(left=.04, right=.98, bottom=.14, top=.88, wspace=.12)
    fig.suptitle('Ocean depth shapes the island waters', fontsize=25, weight='bold', y=.97)
    ax, other = axes
    x, y, w, h = arch['chunks']
    chunk = data['chunk_size']
    depths = np.fromfile(directory / arch['depths'], dtype='<f4').reshape(h, w)
    extent = (x * chunk, (x + w) * chunk, (y + h) * chunk, y * chunk)
    cmap = matplotlib.colors.LinearSegmentedColormap.from_list(
        'seabed', ['#b2d6ba', '#79aaa9', '#4b8195', '#244855', '#14303d'])
    raster = ax.imshow(depths, extent=extent, interpolation='bilinear', cmap=cmap,
                       norm=matplotlib.colors.PowerNorm(.65, vmin=0, vmax=1400))
    owners = read_owners(directory, arch)
    _, edges = boundaries((owners > 0).astype(int), extent, chunk, 1)
    ax.add_collection(LineCollection(edges, colors=PAPER, alpha=.9, linewidths=.7))
    cx, cy, cw, ch = arch['cells']
    ax.imshow(Image.open(directory / arch['land']), extent=(cx, cx + cw, cy + ch, cy),
              interpolation='nearest')
    ax.set(xlim=(area[0], area[0] + area[2]), ylim=(area[1] + area[3], area[1]))
    ax.set_title('Smoothed seabed · white line marks local waters', fontsize=12, pad=15)
    base_map(other, directory, data, area, detail=True)
    other.set_title('Connected island domains', fontsize=12, pad=15)
    for panel in axes:
        panel.set(xlabel='', ylabel='', xticks=[], yticks=[])
    colorbar = fig.colorbar(raster, ax=ax, orientation='horizontal', fraction=.04, pad=.035)
    colorbar.set_label('Native depth units · shallow to deep', fontsize=10)
    fig.text(.04, .045, 'Finished seabed includes island slopes. Outlying coasts can remain separate across deep water.', fontsize=11)
    fig.savefig(directory / 'bathymetry-domains.png', dpi=180)
    plt.close(fig)


def render_comparison(directory, data, previous):
    previous_data = json.loads((previous / 'atlas.json').read_text())
    if previous_data['seed'] != data['seed']:
        raise ValueError('Comparison charts must use the same seed')
    current = next(a for a in data['archipelagos'] if a['id'] == '0:0')
    old = next(a for a in previous_data['archipelagos'] if a['id'] == '0:0')
    if [(i['id'], i['center'], i['bounds']) for i in current['islands']] != [
            (i['id'], i['center'], i['bounds']) for i in old['islands']]:
        raise ValueError('Comparison charts must use the same island layout')
    area = current['cells']
    sources = [(previous, previous_data, 'Before'), (directory, data, 'After · ocean depth and proximity')]
    fig, axes = plt.subplots(1, 2, figsize=(17, 9.4), facecolor=PAPER)
    fig.subplots_adjust(left=.035, right=.98, bottom=.10, top=.88, wspace=.09)
    fig.suptitle('Island domains follow geography', fontsize=26, weight='bold', y=.96)
    for ax, (source, metadata, title) in zip(axes, sources):
        base_map(ax, source, metadata, area, detail=True)
        ax.set_title(title, fontsize=16, pad=15)
        ax.set(xlabel='', ylabel='', xticks=[], yticks=[])
        scale_bar(ax, area, 1000)
    fig.text(.04, .035, 'Same seed and island layout. Boundaries sampled from production ownership; colors identify the same islands.', fontsize=11)
    fig.savefig(directory / 'boundary-comparison.png', dpi=180)
    plt.close(fig)
    examples = [
        ('Southern rectangular territory', [-650, -1550, 2400, 1700]),
        ('Western outer territories', [-3350, -4700, 2000, 2600]),
        ('Northern stretched territories', [-600, -4900, 2100, 2200]),
    ]
    fig, axes = plt.subplots(3, 2, figsize=(13.8, 16), facecolor=PAPER)
    fig.subplots_adjust(left=.055, right=.98, bottom=.035, top=.93, hspace=.20, wspace=.08)
    fig.suptitle('The three reported regions', fontsize=24, weight='bold', y=.98)
    for row, (name, area) in enumerate(examples):
        for col, (source, metadata, title) in enumerate(sources):
            ax = axes[row, col]
            base_map(ax, source, metadata, area, detail=True)
            ax.set_title(f'{name} · {title}', fontsize=11, pad=12)
            ax.set(xlabel='', ylabel='', xticks=[], yticks=[])
    fig.savefig(directory / 'boundary-details.png', dpi=180)
    plt.close(fig)


def render_shapes(directory, data):
    arches = sorted(data['archipelagos'], key=lambda a: (a['id'] != '0:0', a['id']))[:6]
    rows = (len(arches) + 2) // 3
    fig = plt.figure(figsize=(16.5, 5.1 * rows + 1.3), facecolor=PAPER)
    fig.subplots_adjust(left=.035, right=.98, bottom=.09, top=.87, hspace=.22, wspace=.10)
    grid = fig.add_gridspec(rows, 6)
    axes = []
    for index in range(len(arches)):
        row = index // 3
        offset = 3 - min(3, len(arches) - row * 3)
        column = (index % 3) * 2 + offset
        axes.append(fig.add_subplot(grid[row, column:column + 2]))
    fig.suptitle('A richer ocean of islands', fontsize=27, weight='bold', y=.97)
    fig.text(.035, .91, f"Seed {data['seed']} · Finished coastlines and inland pools · Each panel has its own scale", fontsize=12)
    for ax, arch in zip(axes, arches):
        ax.set_facecolor(OCEAN_COLORS[0])
        cx, cy, cw, ch = arch['cells']
        alpha = Image.open(directory / arch['land']).getchannel('A')
        land = Image.new('RGBA', alpha.size, LAND)
        land.putalpha(alpha)
        ax.imshow(land, extent=(cx, cx + cw, cy + ch, cy), interpolation='nearest')
        boxes = np.array([island['bounds'] for island in arch['islands']])
        low = boxes[:, :2].min(axis=0) - 350
        high = (boxes[:, :2] + boxes[:, 2:]).max(axis=0) + 350
        # Equal tile scale within a panel; padding fits the actual geometry
        # instead of cropping a new atlas extent to an old fixed rectangle.
        center = (low + high) / 2
        span = float(max(high - low))
        area = [center[0] - span / 2, center[1] - span / 2, span, span]
        ax.set(xlim=(area[0], area[0] + span), ylim=(area[1] + span, area[1]),
               xticks=[], yticks=[])
        ax.set_title(f"Archipelago {arch['id']} · {len(arch['islands'])} islands", fontsize=13, pad=12)
        scale_bar(ax, area, 2000)
        for spine in ax.spines.values():
            spine.set_color('#819299')
    fig.text(.035, .035, 'Geographic chart colors. In-game water and terrain artwork remain unchanged.', fontsize=11)
    fig.savefig(directory / 'archipelago-shapes.png', dpi=200)
    plt.close(fig)


def render(directory, data):
    chart_style()
    area = data['area']
    selected = next(arch for arch in data['archipelagos'] if arch['id'] == '0:0')
    sx, sy = selected['center']
    local = selected['cells']
    fig = plt.figure(figsize=(16, 12.3), facecolor=PAPER)
    fig.text(.065, .948, 'Simulation domains across the ocean', fontsize=27, weight='bold')
    fig.text(.065, .914, f"Seed {data['seed']}  /  {area[2]:,} × {area[3]:,} tiles  /  Production geography", fontsize=12)
    ax = fig.add_axes([.065, .195, .91, .675])
    broad_stats = base_map(ax, directory, data, area)
    ax.xaxis.set_major_locator(MultipleLocator(10000))
    ax.yaxis.set_major_locator(MultipleLocator(10000))
    for arch in data['archipelagos']:
        cx, cy = arch['center']
        if not (area[0] + 2500 < cx < area[0] + area[2] - 2500 and area[1] + 4500 < cy < area[1] + area[3] - 2000):
            continue
        ax.text(cx, arch['cells'][1] - 200, f"{arch['id']}  ·  {len(arch['islands'])} islands",
                color=PAPER, fontsize=8.5, ha='center', va='bottom',
                bbox={'facecolor': '#1d3946', 'edgecolor': 'none', 'alpha': .90, 'pad': 3})
    ax.add_patch(Rectangle(local[:2], local[2], local[3], fill=False, edgecolor=LAND,
                           linewidth=1.4, linestyle=(0, (4, 3))))
    ax.annotate('Starting archipelago\nSee detail map', (local[0] + local[2], sy - 1000),
                (local[0] + local[2] + 2500, sy - local[3] * .5), color=LAND, fontsize=10,
                arrowprops={'arrowstyle': '-', 'color': LAND, 'linewidth': 1},
                bbox={'facecolor': '#1d3946', 'edgecolor': 'none', 'alpha': .92, 'pad': 4})
    scale_bar(ax, area, 10000)
    legend(fig, .108)
    fig.text(.065, .087,
             f"{len(data['archipelagos'])} archipelagos intersect this view   ·   "
             f"{broad_stats['island_domains']:,} island domains   ·   {broad_stats['ocean_domains']:,} far-ocean domains", fontsize=12, weight='bold')
    fig.text(.065, .057, 'Colors identify geographic domains, independent of player claims and server placement.', fontsize=11)
    fig.text(.065, .035, 'Far-ocean blocks: 1,024 × 1,024 tiles. Every boundary follows 32 × 32 tile chunks. Small islets are emphasized at this scale.', fontsize=10, color='#526770')
    fig.savefig(directory / 'ocean-domains.png', dpi=180)
    plt.close(fig)

    fig = plt.figure(figsize=(14.7, 12), facecolor=PAPER)
    fig.text(.065, .949, 'One archipelago, many independent domains', fontsize=25, weight='bold')
    fig.text(.065, .915, f"Starting archipelago 0:0  /  {local[2]:,} × {local[3]:,} tiles  /  Seed {data['seed']}", fontsize=12)
    ax = fig.add_axes([.07, .185, .64, .70])
    detail_stats = base_map(ax, directory, data, local, detail=True)
    ax.xaxis.set_major_locator(MultipleLocator(2000))
    ax.yaxis.set_major_locator(MultipleLocator(2000))
    scale_bar(ax, local, 1000)
    first = selected['islands'][0]
    home_x, home_y = first['center']
    ax.scatter([home_x], [home_y], s=80, facecolors='none', edgecolors='white', linewidths=1.2, zorder=8)
    ax.annotate('island:0:0/0', (home_x, home_y), (home_x + 500, home_y - 600),
                fontsize=9, color=INK, arrowprops={'arrowstyle': '-', 'color': INK, 'linewidth': .8},
                bbox={'facecolor': PAPER, 'edgecolor': 'none', 'alpha': .95, 'pad': 4})
    side = fig.add_axes([.75, .19, .22, .68])
    side.axis('off')
    paragraphs = [
        (1.0, f"{len(selected['islands'])} island domains", 19, 'bold'),
        (.94, 'Each substantial island has one\npermanent domain and nearby water.\nTiny islets are unclaimable and\ndo not create domains.', 12, 'normal'),
        (.77, 'Waters between islands', 15, 'bold'),
        (.72, 'Each island grows connected water\nterritory by straight-line proximity.\nEnclosed water stays island-owned.', 12, 'normal'),
        (.57, 'Far ocean', 15, 'bold'),
        (.52, 'Finished depths include island slopes.\nEach coastal group is smoothed alone;\ndeep gaps can separate outlying islands.', 12, 'normal'),
        (.35, 'Coastal outer territories', 15, 'bold'),
        (.30, f"A {data['coastal_reach_tiles']}-tile coastal belt is assured.\nShallow shelves extend local waters\nup to {data['shelf_reach_tiles']} tiles. Enclosed bays\nremain assigned even when deep.", 12, 'normal'),
        (.13, 'No host assignment shown', 14, 'bold'),
        (.08, 'Domains can move between hosts\nwithout changing these borders.', 12, 'normal'),
    ]
    for ypos, text, size, weight in paragraphs:
        side.text(0, ypos, text, transform=side.transAxes, va='top', fontsize=size,
                  weight=weight, linespacing=1.6)
    legend(fig, .105)
    fig.text(.07, .075, 'Land: finished coast and pools. Boundaries: actual DomainAtlas ownership sampled at every chunk.', fontsize=10)
    fig.text(.07, .05, 'The ring marks one example domain ID; it does not indicate an existing player claim.', fontsize=10, color='#526770')
    fig.savefig(directory / 'archipelago-domains.png', dpi=180)
    plt.close(fig)
    render_depth(directory, data, selected, local)
    render_shapes(directory, data)
    report = {'seed': data['seed'], 'overview': broad_stats, 'detail': detail_stats,
              'detail_archipelago': selected['id'], 'detail_islands': len(selected['islands']),
              'detail_partition': selected['partition'],
              'total_shelf_chunks': sum(arch['partition']['shelf_chunks'] for arch in data['archipelagos']),
              'images': ['ocean-domains.png', 'archipelago-domains.png', 'bathymetry-domains.png', 'archipelago-shapes.png']}
    (directory / 'report.json').write_text(json.dumps(report, indent=2) + '\n')
    print(json.dumps(report, indent=2))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, default=ROOT / 'builds/domain-map')
    parser.add_argument('--seed', type=int, default=12345)
    parser.add_argument('--reuse', action='store_true', help='Render the existing matching export again')
    parser.add_argument('--compare', type=Path, help='Compare against an earlier export with the same island layout')
    args = parser.parse_args()
    directory = args.output.resolve()
    directory.mkdir(parents=True, exist_ok=True)
    if not args.reuse:
        result = subprocess.run([godot(), '--headless', '--path', str(ROOT), '--script',
                                 'tools/preview/domain_partition_preview.gd', '--', str(directory), str(args.seed)],
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        print(result.stdout, end='')
        if result.returncode or re.search(r'SCRIPT ERROR:|^ERROR:', result.stdout, re.M):
            raise RuntimeError('Godot domain export failed; charts were not rendered')
    data = json.loads((directory / 'atlas.json').read_text())
    if data['seed'] != args.seed:
        raise ValueError('Existing chart seed differs; omit --reuse to export the requested seed')
    render(directory, data)
    if args.compare:
        render_comparison(directory, data, args.compare.resolve())
        report = json.loads((directory / 'report.json').read_text())
        report['images'].extend(['boundary-comparison.png', 'boundary-details.png'])
        (directory / 'report.json').write_text(json.dumps(report, indent=2) + '\n')


if __name__ == '__main__':
    main()
