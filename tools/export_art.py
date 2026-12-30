#!/usr/bin/env python3
"""Export saved Aseprite families at native size. No painting or palette changes."""
import argparse
from contextlib import contextmanager
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

from cluster import ROOT, godot
from art.tree_receivers import refit

REGISTRY = 'tools/art/slices.json'
RECEIPT = 'art/exports.json'
CATALOGUE = 'art/.catalogue.js'
MESH = 'asset/vegetation/mesh-catalog.res'
TERRAIN = 'asset/terrain/temperate-atlas.res'
TERRAIN_SCRIPT = 'core/rendering/temperate_terrain_atlas.gd'
MESH_SOURCES = (
    'tools/art/prepare.gd', 'tools/art/mesh_resources.gd', 'tools/art/crown_lod.gd',
    'core/world/world_types.gd', 'core/generation/world_climate.gd', 'core/world/settlement_art.gd',
    'core/rendering/mesh_object_catalog.gd', 'core/rendering/native_pixel_geometry.gd',
    'core/rendering/sprite_shadow.gd',
    'core/rendering/lightloom_tree_geometry.gd', 'core/rendering/woodland_prop_geometry.gd',
    'core/rendering/ellipsoid_shadow_geometry.gd', 'core/rendering/woodland_prop_batch.gd',
    'core/rendering/contact_occlusion.gd', 'core/rendering/canopy_neighbours.gd',
    'core/rendering/grass_mesh_builder.gd', 'core/rendering/shrub_mesh_builder.gd',
    'core/rendering/foliage_chunk_builder.gd', 'asset/vegetation/pixelage/grass_plane.glb',
)


@contextmanager
def export_lock(*, read_only):
    # The marker stays put when PNGs and receipts are atomically replaced.
    # Aseprite itself can keep saving the editable masters during an export.
    with (ROOT / 'art/.gdignore').open('rb') as marker:
        fcntl.flock(marker, fcntl.LOCK_SH if read_only else fcntl.LOCK_EX)
        yield


def require(ok, message):
    if not ok:
        raise ValueError(message)


def unique(pairs):
    result = {}
    for key, value in pairs:
        require(key not in result, f'Duplicate ID or field: {key}')
        result[key] = value
    return result


def read(path):
    return json.loads((ROOT / path).read_text(encoding='utf-8'), object_pairs_hook=unique)


def sha(path):
    return hashlib.sha256((ROOT / path).read_bytes()).hexdigest()


def master(key):
    return f'art/{key}.aseprite'


def rectangle(spec, frame):
    x, y = spec['at']
    w, h = spec['size']
    dx, dy = spec.get('stride', (0, h))
    left, top = x + frame * dx, y + frame * dy
    return left, top, left + w, top + h


def inventory(registry):
    """Every slice has one destination. Different families can share an atlas."""
    atlases = registry['atlases']
    drawings, boxes = {}, {}
    for key, family in registry['families'].items():
        require(re.fullmatch(r'[a-z0-9-]+/[a-z0-9-]+', key), f'Invalid family: {key}')
        count = family['frames']
        points = [family.get('source_offset', [0, 0]), *family.get('margin_marks', [])]
        require(all(isinstance(p, list) and len(p) == 2 and all(type(n) is int for n in p) for p in points),
                f'Invalid sheet coordinates: {key}')
        require(type(count) is int and count > 0 and family['slices'], f'Empty family: {key}')
        for name, spec in family['slices'].items():
            png = spec['png']
            require(re.fullmatch(r'asset/(?:[\w.-]+/)*[\w.-]+\.png', png)
                    and '..' not in png and '/source/' not in png, f'Invalid target: {png}')
            require(name and name not in drawings, f'Duplicate or empty slice ID: {name}')
            drawings[name] = spec
            w, h = spec['size']
            x, y = spec['pivot']
            require(all(type(n) is int for n in (w, h, x, y)) and w > 0 and h > 0
                    and 0 <= x <= w and 0 <= y <= h, f'Bad size or pivot: {name}')
            require(not key.startswith('trees/') or w % 2 == 0, f'Odd tree width: {name}')
            if png not in atlases:
                require(png not in boxes and 'at' not in spec and 'stride' not in spec
                        and count == 1, f'Invalid target: {name}')
                boxes[png] = []
                continue
            aw, ah = atlases[png]
            coords = (aw, ah, *spec['at'], *spec.get('stride', (0, h)))
            require(all(type(n) is int for n in coords), f'Fractional atlas coordinate: {name}')
            for frame in range(count):
                a, b, c, d = rectangle(spec, frame)
                require(0 <= a < c <= aw and 0 <= b < d <= ah, f'Outside {png}: {name}')
                for left, top, right, bottom, other in boxes.setdefault(png, []):
                    require(a >= right or c <= left or b >= bottom or d <= top,
                            f'Overlapping targets in {png}: {name}, {other}')
                boxes[png].append((a, b, c, d, name))
    require(atlases.keys() <= boxes.keys(), 'Unreferenced atlas in registry')
    found = {p.relative_to(ROOT).as_posix() for p in (ROOT / 'art').rglob('*.aseprite')}
    expected = {master(k) for k in registry['families']}
    require(found == expected, f'Missing or unregistered masters: {sorted(expected ^ found)}')
    return {s['png']: s for s in drawings.values()}


def asset(url):
    require(url.startswith('res://asset/') and '..' not in url, f'Unknown asset path: {url}')
    return url[6:]


def catalogue(registry):
    # The file:// viewer works offline. Use the same rectangles as the export.
    rows = {key: [[name, spec['png'], *spec['size'], *spec['pivot'], *spec.get('at', (0, 0)),
                   *spec.get('stride', (0, spec['size'][1])), family['frames']]
                  for name, spec in family['slices'].items()]
            for key, family in registry['families'].items()}
    return 'const families = ' + json.dumps(rows, separators=(',', ':')) + ';\n'


def resource_inputs(drawings):
    """Use the same six active registrations as Godot."""
    plan = 'asset/vegetation/mesh-objects.json'
    data = read(plan)
    mesh = set(MESH_SOURCES) | {plan}
    meshes = {}
    for role in ('tree_family', 'regional_tree_family', 'woodland_details',
                 'island_details', 'biome_details', 'settlement_details'):
        family = asset(data[role])
        mesh.add(family)
        for entry in read(family)['variants']:
            manifest = asset(entry['manifest'])
            item = read(manifest)
            png, geometry = asset(item['art']), asset(item['geometry'])
            require(png not in meshes and png in drawings, f'Duplicate or missing live sprite: {png}')
            spec = drawings[png]
            require((item['root'], item['native_size']) == (spec['pivot'], spec['size']),
                    f'Native pivot or size mismatch: {manifest}')
            require(item['logical_cell_size'] == [16, 16], f'Wrong cell reference: {manifest}')
            meshes[png] = manifest, geometry
            mesh.update((manifest, png, geometry, str(Path(png).with_name('ground-ambient.png'))))
    shrubs = 'asset/vegetation/bushes.json'
    mesh.add(shrubs)
    cards = read(shrubs)
    size = [cards['size']] * 2
    require(cards['sprites'], 'Missing shrub cards')
    for path in cards['sprites']:
        png = asset(path)
        require(png in meshes and drawings[png]['size'] == size, f'Invalid shrub card: {png}')
    unused = {p for p in drawings if p.endswith('/art.png')} - meshes.keys()
    require(not unused, f'Unregistered art: {sorted(unused)}')
    for material in data['materials'].values():
        mesh.update(asset(t) for t in material['textures'].values())
    declared = (ROOT / TERRAIN_SCRIPT).read_text().split('const INPUTS = [', 1)[1].split(']', 1)[0]
    terrain = re.findall(r'"res://([^"]+)"', declared)
    require('asset/Tiles.png' in terrain, 'Cannot locate terrain references')
    return meshes, {MESH: mesh, TERRAIN: set(terrain) | {'tools/art/prepare.gd'}}


def check_assets(drawings, meshes):
    """Flag orphan paint before it reaches an all-resources Godot export."""
    allowed = set(drawings) | {
        'asset/branding/endless-warfare-256.png',
        'asset/terrain/meadow-coordinates.png',
        'asset/vegetation/pixelage/grass_round.png',
        'asset/vegetation/pixelage/grass_thin.png',
    }
    allowed.update(str(Path(p).with_name('ground-ambient.png')) for p in meshes)
    for folder, dirs, files in os.walk(ROOT / 'asset'):
        for directory in dirs:
            require(directory not in ('originals', 'source', 'art-studies'),
                    f'Archive inside game assets: {Path(folder) / directory}')
        for name in files:
            path = (Path(folder) / name).relative_to(ROOT).as_posix()
            if name.lower().endswith('.png'):
                require(path in allowed, f'Unregistered game PNG: {path}')
            if name.lower().endswith('.import'):
                require((ROOT / path[:-7]).is_file(), f'Orphaned import: {path}')
    require((ROOT / 'art/.gdignore').is_file(), 'The art/ directory needs .gdignore')


def fingerprint(paths):
    files = {p: sha(p) for p in sorted(paths)}
    return hashlib.sha256(json.dumps(files, sort_keys=True).encode()).hexdigest()


def aseprite_bin():
    return os.environ.get('ASEPRITE_BIN') or shutil.which('aseprite') or '/Applications/Aseprite.app/Contents/MacOS/aseprite'


def aseprite(temp, registry, keys, masks=None):
    executable = aseprite_bin()
    families = [dict(key=k, **registry['families'][k]) for k in keys]
    targets = {s['png'] for f in families for s in f['slices'].values()}
    for dest in targets:
        (temp / dest).parent.mkdir(parents=True, exist_ok=True)
    request = {'families': families, 'atlases': registry['atlases'],
               'masks': {path: True for path in masks or ()}}
    (temp / 'request.json').write_text(json.dumps(request))
    subprocess.run([executable, '-b', '--script-param', f'root={ROOT}', '--script-param',
                    f'temp={temp}', '--script', 'tools/art/export.lua'], cwd=ROOT, check=True)
    require((temp / 'result.json').is_file(), 'Aseprite rejected the export. See the message above.')
    changes = sorted(json.loads((temp / 'result.json').read_text()))
    require(set(changes) <= targets, 'Unexpected output from Aseprite')
    return changes


def tree_masks(folder, registry, keys):
    """Use slice IDs, never directory order, to bind optional native masks."""
    if folder is None:
        return {}
    masks = {}
    for key in keys:
        if not key.startswith('trees/'):
            continue
        for name, spec in registry['families'][key]['slices'].items():
            path = folder / (name + '.bin')
            if path.is_file():
                masks[spec['png']] = path.read_bytes()
    require(masks, f'No masks for the selected tree slices in {folder}')
    return masks


def bind(temp, changes, meshes, masks=None):
    """Palette edits keep the fit. A new silhouette can supply its own materials."""
    masks = masks or {}
    files = list(changes)

    def hashes(path, **values):
        text = (ROOT / path).read_text()
        for field, digest in values.items():
            text, hits = re.subn(r'("' + field + r'"\s*:\s*")[a-f0-9]{64}"',
                                 lambda m: m[1] + digest + '"', text)
            require(hits == 1, f'No unique {field} in {path}')
        (temp / path).write_text(text)
        files.append(path)

    for png in sorted(set(changes) | masks.keys()):
        digest = sha(temp / png) if png in changes else sha(png)
        if png == 'asset/terrain/meadow.png':
            hashes('asset/terrain/meadow-coordinates.json', source_sha256=digest)
        if png not in meshes:
            continue
        manifest, geometry = meshes[png]
        raw = (temp / (png + '.rgba')).read_bytes()
        require(set(raw[3::4]) <= {0, 255}, f'Use opaque or transparent pixels in {png}')
        if png in masks:
            fitted = refit(read(geometry), masks[png], raw)
            fitted['source_sha256'] = digest
            text = json.dumps(fitted, indent=2, allow_nan=False) + '\n'
            if text != (ROOT / geometry).read_text():
                (temp / geometry).write_text(text)
                files.append(geometry)
        else:
            require(not masks or not manifest.endswith('/tree.json'), f'Missing mask for changed tree: {png}')
            hashes(geometry, source_sha256=digest)
        if manifest.endswith('/tree.json') and png in changes:
            hashes(manifest, source_sha256=digest, native_rgba_sha256=hashlib.sha256(raw).hexdigest())
    return files


def engine(*args):
    result = subprocess.run([godot(), '--headless', '--path', str(ROOT), *map(str, args)],
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, cwd=ROOT)
    if (result.returncode or 'ERROR:' in result.stdout
            or ('--script' in args and 'ART_RESOURCES_OK' not in result.stdout)):
        print(result.stdout, file=sys.stderr)
        raise RuntimeError('Godot could not prepare the exported resources')


def replace(temp, path, originals):
    target = ROOT / path
    previous = temp / 'originals' / path
    if target.exists():
        previous.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(target, previous)
    target.parent.mkdir(parents=True, exist_ok=True)
    (temp / path).replace(target)
    originals[path] = previous


def publish(temp, files, inputs, previous, masters, drawings, registry_hash, index):
    """Godot imports by project path. Roll back on failure before publishing the receipt."""
    originals = {}
    try:
        for path in files:
            replace(temp, path, originals)
        pending = {}
        resources = {}
        for dest, paths in inputs.items():
            signature = fingerprint(paths)
            last = previous.get('resources', {}).get(dest, {})
            if (signature != last.get('inputs') or not (ROOT / dest).exists()
                    or sha(dest) != last.get('sha256')):
                pending[dest] = signature
            resources[dest] = {'inputs': signature}
        if files or pending:
            engine('--import')
        if pending:
            engine('--script', 'res://tools/art/prepare.gd', '--', temp,
                   pending.get(MESH, '-'), pending.get(TERRAIN, '-'))
            for dest in pending:
                (temp / dest).parent.mkdir(parents=True, exist_ok=True)
                (temp / Path(dest).name).replace(temp / dest)
                replace(temp, dest, originals)
        for dest in resources:
            resources[dest]['sha256'] = sha(dest)
        receipt = {'registry': registry_hash, 'masters': masters,
                   'png': {path: sha(path) for path in drawings}, 'resources': resources}
        (temp / 'art').mkdir(exist_ok=True)
        if not (ROOT / CATALOGUE).exists() or (ROOT / CATALOGUE).read_text() != index:
            (temp / CATALOGUE).write_text(index)
            replace(temp, CATALOGUE, originals)
        if receipt != previous:
            (temp / RECEIPT).write_text(json.dumps(receipt, indent=2, sort_keys=True) + '\n')
            replace(temp, RECEIPT, originals)
        return list(pending)
    except BaseException:
        for path, saved in reversed(originals.items()):
            if saved.exists():
                saved.replace(ROOT / path)
            else:
                (ROOT / path).unlink(missing_ok=True)
        raise


def verify(previous, current, drawings, inputs, registry_hash, *, published_only=False):
    # Packaging a known export while the artist is painting still checks every
    # shipped byte and dependency. Only the working copies may have changed.
    pending = [p for p, h in current.items() if previous.get('masters', {}).get(p) != h]
    stale = [] if published_only else pending.copy()
    if (previous.get('registry') != registry_hash
            or set(previous.get('masters', {})) != set(current)
            or set(previous.get('png', {})) != set(drawings)
            or set(previous.get('resources', {})) != set(inputs)):
        stale.append(REGISTRY)
    for path in drawings:
        if not (ROOT / path).is_file() or previous.get('png', {}).get(path) != sha(path):
            stale.append(path)
    for dest, paths in inputs.items():
        entry = previous.get('resources', {}).get(dest, {})
        if (not (ROOT / dest).is_file() or sha(dest) != entry.get('sha256')
                or fingerprint(paths) != entry.get('inputs')):
            stale.append(dest)
    require(not stale, f'Stale art ({len(stale)}): {", ".join(stale[:8])}. Run python3 tools/export_art.py')
    return pending


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('families', nargs='*', help='E.g. trees/tropical. Default: all.')
    parser.add_argument('--tree-masks', type=Path, metavar='DIR',
                        help='Register redrawn trees from native <slice ID>.bin material masks')
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument('--check', action='store_true', help='Check saved outputs without Aseprite or Godot')
    modes.add_argument('--check-published', action='store_true',
                       help='Check all published outputs and report unexported Aseprite edits')
    modes.add_argument('--verify', action='store_true', help='Also re-export and compare every pixel in a temporary folder')
    args = parser.parse_args()
    if args.check_published:
        args.check = True
    if args.families and (args.check or args.verify):
        parser.error('Checks cover the whole collection. Omit family names.')
    if args.tree_masks and args.check:
        parser.error('Use --verify to check tree masks against paint.')
    if hasattr(os, 'nice'):
        os.nice(10)
    with export_lock(read_only=args.check or args.verify):
        export(args)


def export(args):
    registry = read(REGISTRY)
    drawings = inventory(registry)
    meshes, inputs = resource_inputs(drawings)
    check_assets(drawings, meshes)
    registry_hash = sha(REGISTRY)
    current = {master(k): sha(master(k)) for k in registry['families']}
    previous = read(RECEIPT) if (ROOT / RECEIPT).is_file() else {}
    keys = sorted({k.removeprefix('art/').removesuffix('.aseprite') for k in args.families}
                  or registry['families'])
    for key in keys:
        require(key in registry['families'], f'Unknown family: {key}')
    masks = tree_masks(args.tree_masks, registry, keys)
    index = catalogue(registry)
    if args.check or args.verify:
        require((ROOT / CATALOGUE).is_file() and (ROOT / CATALOGUE).read_text() == index,
                'Stale catalogue. Run python3 tools/export_art.py')
        pending = verify(previous, current, drawings, inputs, registry_hash, published_only=args.check_published)
        if args.check:
            for path in pending:
                print(f'  Unpublished draft: {path}')
            print(f'Checked art export: {len(current)} families, {len(drawings)} PNGs.')
            return
    if args.families:
        require(previous.get('registry') == registry_hash, 'Registry changed. Export all families once.')
        for p in drawings:
            require((ROOT / p).is_file() and sha(p) == previous['png'].get(p),
                    f'Changed outside Aseprite: {p}. Export all families to restore it.')
    base = ROOT / 'builds'
    base.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='aseprite-', dir=base) as folder:
        temp = Path(folder)
        (temp / '.gdignore').touch()
        changes = aseprite(temp, registry, keys, masks)
        if args.verify:
            for path, digest in current.items():
                require(sha(path) == digest, f'{path} changed during verification. Please retry.')
            require(not changes, f'Export differs: {changes[:8]}')
            if masks:
                pending = bind(temp, changes, meshes, masks)
                require(not pending, f'Tree registration differs: {pending[:8]}')
            print(f'Verified {len(keys)} families against {len(drawings)} PNGs.')
            return
        masters = previous.get('masters', {}).copy() if args.families else {}
        for key in keys:
            path = master(key)
            require(current[path] == sha(path), f'{path} changed during export. Please retry.')
            masters[path] = current[path]
        files = bind(temp, changes, meshes, masks)
        updated = publish(temp, files, inputs, previous, masters, drawings, registry_hash, index)
        print(f'Families: {len(keys)}. Changed PNGs: {len(changes)}. Updated resources: {len(updated)}.')
        for name in list(changes)[:10] + updated:
            print('  ' + name)
        for path in current:
            if masters.get(path) != sha(path):
                print(f'  Pending: {path}')


if __name__ == '__main__':
    try:
        main()
    except (KeyError, OSError, TypeError, ValueError, RuntimeError, subprocess.CalledProcessError) as error:
        sys.exit(f'Art export failed: {error}')
