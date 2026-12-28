"""Plan native sprite dimensions from physical size and the authoring camera.

This optional calculator only reports a size for a new drawing.
"""
import argparse
import json
import math
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def _constant(path, name):
    match = re.search(rf'^const {name} = ([\d.]+)', path.read_text(), re.MULTILINE)
    if not match:
        raise ValueError(f'Missing literal calibration constant: {name}')
    return float(match.group(1))


CELL_PIXELS = _constant(ROOT / 'core/world/world_types.gd', 'CELL_PIXELS')
CELL_METRES = _constant(ROOT / 'core/world/world_types.gd', 'CELL_METRES')
CAMERA_ELEVATION = _constant(ROOT / 'core/rendering/foliage_chunk_builder.gd', 'CAMERA_PITCH')
PIXELS_PER_METRE = CELL_PIXELS / CELL_METRES


def plan_size(height_metres, crown_spread_metres, crown_depth_metres,
              crown_base_metres, camera_elevation_degrees=CAMERA_ELEVATION):
    """Project an upright trunk and ellipsoidal crown, rooted at ground zero.

    Camera elevation is measured above the ground. A vertical segment projects
    as H*cos(elevation); crown depth adds its sin(elevation) contribution.
    The ellipse support function gives the complete crown silhouette rather
    than adding two incompatible extrema of the same ellipsoid.
    """
    dimensions = (height_metres, crown_spread_metres, crown_depth_metres,
                  crown_base_metres, camera_elevation_degrees)
    if not all(math.isfinite(value) for value in dimensions):
        raise ValueError('Physical dimensions and camera elevation must be finite')
    if min(height_metres, crown_spread_metres, crown_depth_metres) <= 0:
        raise ValueError('Height, crown spread and crown depth must be positive')
    if not 0 <= crown_base_metres < height_metres:
        raise ValueError('Crown base must lie between ground and the tree top')
    if not 0 <= camera_elevation_degrees <= 90:
        raise ValueError('Camera elevation is measured from 0 to 90 degrees')
    angle = math.radians(camera_elevation_degrees)
    center_height = (height_metres + crown_base_metres) * .5
    vertical_radius = (height_metres - crown_base_metres) * .5
    projected_radius = math.hypot(math.cos(angle) * vertical_radius,
                                  math.sin(angle) * crown_depth_metres * .5)
    top = (math.cos(angle) * center_height + projected_radius) * PIXELS_PER_METRE
    bottom = min(0.0, (math.cos(angle) * center_height - projected_radius) * PIXELS_PER_METRE)
    width = math.ceil(crown_spread_metres * PIXELS_PER_METRE)
    # cos(90 degrees) is a tiny positive float, not mathematical zero.
    # Avoid adding a spurious row at exact integer projection boundaries.
    height = math.ceil(top-1e-9) - math.floor(bottom+1e-9)
    # One transparent pixel on each edge; an odd width gets one extra empty
    # column. Even-width registration never changes the source ink.
    canvas_width = width + 2
    canvas_width += canvas_width % 2
    return {
        'height_metres': height_metres,
        'crown_spread_metres': crown_spread_metres,
        'crown_depth_metres': crown_depth_metres,
        'crown_base_metres': crown_base_metres,
        'cell_metres': CELL_METRES,
        'logical_cell_pixels': int(CELL_PIXELS),
        'pixels_per_metre': PIXELS_PER_METRE,
        'camera_elevation_degrees': camera_elevation_degrees,
        'vertical_segment_pixels': height_metres * math.cos(angle) * PIXELS_PER_METRE,
        'projected_ink_size': [width, height],
        'suggested_canvas_size': [canvas_width, height + 2],
        'root_up_pixels': top,
        'model': 'Upright trunk and ellipsoidal crown; dimensions are generation targets, not a resize command',
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--height', type=float, required=True, help='Representative real height in metres, not the species record maximum')
    parser.add_argument('--spread', type=float, required=True, help='Crown width in metres')
    parser.add_argument('--depth', type=float, required=True, help='Crown depth in metres')
    parser.add_argument('--crown-base', type=float, required=True, help='Height of the lowest substantial foliage in metres')
    parser.add_argument('--camera-elevation', type=float, default=CAMERA_ELEVATION)
    parser.add_argument('--output', type=Path)
    args = parser.parse_args()
    result = plan_size(args.height, args.spread, args.depth, args.crown_base, args.camera_elevation)
    encoded = json.dumps(result, indent=2) + '\n'
    if args.output:
        args.output.write_text(encoded)
    print(encoded, end='')


if __name__ == '__main__':
    main()
