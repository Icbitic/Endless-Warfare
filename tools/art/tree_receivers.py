"""Register native bark and leaf masks against a tree's lighting geometry.

This step consumes classifications, never colour. The cast silhouette still
comes from the PNG. The ellipsoids provide receiving depths and normals.
"""
from math import cos, radians, sin, sqrt


def bounds(points):
    x, y = zip(*points)
    return min(x), min(y), max(x), max(y)


def crowns(leaves):
    """Fit the three canopy probes used by the existing renderer."""
    l, t, r, b = bounds(leaves)
    # In normalized space a tall conifer and a broad acacia can use the
    # same starting positions. Let the centres follow asymmetrical growth.
    w, h = r - l + 1, b - t + 1
    centers = [(l + w * x, t + h * y) for x, y in ((.5, .18), (.2, .7), (.8, .7))]
    for _ in range(6):
        groups = [[], [], []]
        for x, y in leaves:
            distance = [((x - u) / w) ** 2 + ((y - v) / h) ** 2 for u, v in centers]
            groups[distance.index(min(distance))].append((x, y))
        for group in groups:
            if not group:
                group.append(max(groups, key=len).pop())
        centers = [tuple(sum(axis) / len(axis) for axis in zip(*group)) for group in groups]
    return groups


def refit(geometry, mask, rgba):
    """Return a fresh, reproducible registration for the exact supplied alpha."""
    w, h = geometry['native_size']
    name = geometry['tree_id']
    if len(mask) != w * h or len(rgba) != w * h * 4:
        raise ValueError(f'{name}: expected {w} × {h} native pixels')
    if set(mask) - {0, 1, 2} or mask.count(1) < 3 or 2 not in mask:
        raise ValueError(f'{name}: expected 0 outside, 1 for leaves and 2 for bark')
    for i, alpha in enumerate(rgba[3::4]):
        if alpha != (255 if mask[i] else 0):
            raise ValueError(f'{name}: mask differs from alpha at ({i % w}, {i // w})')

    root_x, root_y = geometry['root']
    pitch = radians(geometry['camera_pitch_degrees'])
    c, s = cos(pitch), sin(pitch)
    leaves, wood = ([(i % w + .5, i // w + .5) for i, tag in enumerate(mask) if tag == kind]
                    for kind in (1, 2))
    shapes = []

    def add(points, label, role):
        left, top, right, bottom = bounds(points)
        x, y = (left + right) * .5, (top + bottom) * .5
        # Overlap adjacent probes a little to keep the joins rounded.
        rx, rv = (right - left + 1) * .57, (bottom - top + 1) * .57
        up = root_y - y
        if role == 'crown':
            cy = .8 * up + .225 * h
            ry = rz = rv
        else:
            # A narrow stem stands more upright than a mass of leaves.
            cy = max(.25, up * 1.4)
            rz = min(2.3, rx, rv)
            ry = sqrt(rv * rv - (s * rz) ** 2) / c
        center = [x - root_x, cy, (c * cy - up) / s]
        shapes.append(dict(name=label, role=role, center=center, radii=[rx, ry, rz],
                           projection=[x, y, rx, rv]))

    for label, group in zip(('upper', 'left', 'right'), crowns(leaves)):
        add(group, label + '-crown', 'crown')
    # Follow the bends of the exposed stem. Four sections plus the three
    # crowns stay within the shader's eight-probe limit.
    _, top, _, bottom = bounds(wood)
    count = min(4, 1 + int((bottom - top) / 8))
    bands = [[] for _ in range(count)]
    for x, y in wood:
        bands[int(count * (y - top) / (bottom - top + 1))].append((x, y))
    for i, points in enumerate(bands):
        if points:
            add(points, f'stem-{i}', 'trunk')

    def surface(shape, x, y):
        # Intersect the orthographic pixel ray with the front of the
        # ellipsoid. A painted fringe uses the closest tangent depth.
        u, v, rx, rv = shape['projection']
        _, ry, rz = shape['radii']
        d2 = ((x - u) / rx) ** 2 + ((y - v) / rv) ** 2
        center = shape['center'][1] + (v - y) * c * (ry / rv) ** 2
        front = center + s * ry * rz / rv * sqrt(max(0., 1. - d2))
        return min(0., 1. - d2), front

    heights = [0.] * len(mask)
    for i, tag in enumerate(mask):
        if tag:
            probes = shapes[:3] if tag == 1 else shapes[3:]
            _, height = max(surface(shape, i % w + .5, i // w + .5) for shape in probes)
            heights[i] = round(max(.01, height), 5)
    fit = dict(native_mask=True, crown_pixels=len(leaves), wood_pixels=len(wood),
               receiver_height_range=[min(filter(bool, heights)), max(heights)])
    return dict(geometry, receiver_material=list(mask), receiver_heights=heights,
                primitives=shapes, fit=fit)
