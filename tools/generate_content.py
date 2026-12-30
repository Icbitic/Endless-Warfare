#!/usr/bin/env python3
"""Compile validated content into immutable Godot and native lookup tables."""
import argparse
import hashlib
import json
import math
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / 'content/builtin.json'
GODOT = ROOT / 'core/world/builtin_content.gd'
NATIVE = ROOT / 'native/src/content_rules.hpp'
KINDS = {'atlas', 'terrain', 'sprite', 'mesh', 'bridge', 'farm_row', 'roof'}
MATERIALS = {'water', 'grass', 'mud', 'sand'}
SHADOW_PARTS = {'box', 'connected_box', 'sprite', 'shrub'}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def canonical(value):
    return json.dumps(value, sort_keys=True, separators=(',', ':'), ensure_ascii=True)


def digest(value):
    return hashlib.sha256(canonical(value).encode()).hexdigest()


def compile_shadows(profiles):
    require(isinstance(profiles, dict) and 'none' in profiles, 'Shadow profiles require an explicit none profile')
    for id_, profile in profiles.items():
        label = f'shadow {id_}'
        require(isinstance(id_, str) and (id_ == 'none' or re.fullmatch(r'[a-z][a-z0-9_]*:[a-z][a-z0-9_]*', id_)), f'{label}: invalid ID')
        require(isinstance(profile, dict) and set(profile) == {'anchor', 'parts'}, f'{label}: unknown or missing fields')
        vector = lambda value, size: isinstance(value, list) and len(value) == size and all(type(n) in (int, float) and math.isfinite(n) for n in value)
        require(vector(profile['anchor'], 2), f'{label}: invalid ground anchor')
        require(isinstance(profile['parts'], list), f'{label}: parts must be a list')
        single = set()
        for part in profile['parts']:
            require(isinstance(part, dict) and part.get('kind') in SHADOW_PARTS, f'{label}: unknown part kind')
            kind = part['kind']
            if kind in {'box', 'connected_box'}:
                require(set(part) == {'kind', 'center', 'size'}, f'{label}: unknown or missing solid part fields')
                require(vector(part['center'], 3) and vector(part['size'], 3) and all(n > 0 for n in part['size']), f'{label}: invalid solid dimensions')
                if kind == 'connected_box':
                    require(part['center'][0] > 0 and part['center'][0] >= part['size'][0] / 2, f'{label}: connected part must point toward the positive X neighbour')
            else:
                fields = {'kind', 'height', 'width'} if kind == 'shrub' else {'kind', 'height'}
                require(set(part) == fields, f'{label}: unknown or missing silhouette fields')
                require(type(part['height']) in (int, float) and math.isfinite(part['height']) and part['height'] > 0, f'{label}: invalid silhouette height')
                require(kind not in single, f'{label}: repeated {kind} part')
                single.add(kind)
                if kind == 'shrub':
                    require(vector(part['width'], 2) and 0 < part['width'][0] <= part['width'][1], f'{label}: invalid shrub widths')
    require(not profiles['none']['parts'], 'The none shadow profile must be empty')
    return {key: profiles[key] for key in sorted(profiles)}


def regional_finishes():
    # Row order is part of a saved cell. Each style occupies one 16-pixel strip.
    rows = json.loads((ROOT / 'crates/terrain/data/traditions.json').read_text())
    registry = json.loads((ROOT / 'tools/art/slices.json').read_text())
    cells = ('wall side post sash door side-door chest desk rug-west rug-east '
             'bed-west bed-east floor-nw floor-ne floor-sw floor-se').split()
    require(0 < len(rows) <= 249 and len(rows) % 8 == 0, 'Invalid finish count')
    require(len({row['id'] for row in rows}) == len(rows), 'Repeated finish ID')
    sheets = []
    for i, row in enumerate(rows):
        key = row['family']
        path = f'asset/structures/regions/{key}.png'
        if i % 8 == 0:
            require(path not in sheets and registry['atlases'][path] == [256, 128], path)
            sheets.append(path)
        require(path == sheets[-1], 'Finish family crosses a sheet boundary')
        slots = registry['families'][f'buildings/regional-{key}']['slices']
        for x, slot in enumerate(cells):
            name = row['id'] + '-' + slot
            require(slots.get(name) == dict(png=path, at=[x * 16, i % 8 * 16],
                    size=[16, 16], pivot=[8, 16]), f'Incorrect native finish slot {name}')
    details = []
    for role in ('halls', 'workshops', 'remains', 'thresholds', 'left', 'right'):
        path = f'asset/structures/regions/places-{role}.png'
        slots = registry['families'][f'buildings/places-{role}']['slices']
        require(registry['atlases'][path] == [256, 128] and len(slots) == len(rows), path)
        for i, row in enumerate(rows):
            name = row['id'] + '-' + role
            require(slots.get(name) == dict(png=path, at=[i % 16 * 16, i // 16 * 16],
                    size=[16, 16], pivot=[8, 16]), f'Incorrect district detail slot {name}')
        details.append('res://' + path)
    return ['const REGIONAL_SHEETS = ' + json.dumps(['res://' + path for path in sheets]),
            'const DISTRICT_SHEETS = ' + json.dumps(details),
            'const REGIONAL_MUSIC = ' + json.dumps([r['music'] for r in rows]), '']


def compile_content(spec):
    require(set(spec) == {'layers', 'flags', 'tiles', 'shadow_profiles'}, 'Unknown or missing content fields')
    shadows = compile_shadows(spec['shadow_profiles'])
    layers, flags = spec['layers'], spec['flags']
    for label, values in [('layer', layers), ('flag', flags)]:
        require(isinstance(values, list) and values and len(values) == len(set(values)), f'Duplicate or empty {label} list')
        require(all(isinstance(v, str) and re.fullmatch(r'[a-z][a-z0-9_]*', v) for v in values), f'Invalid {label} key')
    require(layers == ['terrain', 'path', 'floor', 'fence', 'wall', 'plant', 'roof'], 'Layer storage layout must match WorldChunkData')
    require(len(flags) <= 63, 'Flags must fit in signed 64-bit Godot masks')
    tiles = spec['tiles']
    require(isinstance(tiles, list) and tiles, 'Content requires tiles')
    records, ids, keys, values = [], set(), set(), set()
    groups = sorted({tile['visual']['connection_group'] for tile in tiles if 'connection_group' in tile['visual']})
    require(len(groups) <= 63, 'Connection groups must fit in signed 64-bit masks')
    for tile in tiles:
        require(set(tile) == {'value', 'id', 'key', 'layer', 'flags', 'visual'}, 'Unknown or missing tile fields')
        value, id_, key, layer = (tile[k] for k in ['value', 'id', 'key', 'layer'])
        require(type(value) is int and value >= 0 and value not in values, 'Duplicate or invalid numeric tile value')
        require(isinstance(id_, str) and re.fullmatch(r'[a-z][a-z0-9_]*:[a-z][a-z0-9_]*', id_) and id_ not in ids, 'Duplicate or invalid content ID')
        require(isinstance(key, str) and re.fullmatch(r'[A-Z][A-Z0-9_]*', key) and key not in keys, 'Duplicate or invalid tile key')
        require(layer in layers, f'{id_}: unknown layer')
        tile_flags = tile['flags']
        require(isinstance(tile_flags, list) and len(tile_flags) == len(set(tile_flags)) and all(f in flags for f in tile_flags), f'{id_}: unknown or duplicate flag')
        visual = dict(tile['visual'])
        allowed = {'kind', 'source', 'atlas_layer', 'material', 'mesh', 'shadow', 'meadow_density', 'region', 'row_stage', 'spatial_bush', 'connection_group', 'connects_to'}
        require(set(visual) <= allowed and visual.get('kind') in KINDS, f'{id_}: invalid visual kind or fields')
        require(type(visual.get('source')) is int and visual['source'] >= -1, f'{id_}: invalid atlas source')
        visual.setdefault('atlas_layer', layer)
        require(layer not in {'fence', 'wall', 'plant'} or 'shadow' in visual, f'{id_}: above-ground objects must declare a shadow profile or none')
        visual.setdefault('shadow', 'none')
        visual.setdefault('meadow_density', 0)
        visual.setdefault('spatial_bush', False)
        visual.setdefault('row_stage', -1)
        visual.setdefault('region', [0, 0, 0, 0])
        require(visual['atlas_layer'] in layers and isinstance(visual['shadow'], str) and visual['shadow'] in shadows, f'{id_}: unknown atlas layer or shadow profile')
        for number in ['meadow_density']:
            require(type(visual[number]) in (float, int) and math.isfinite(visual[number]) and visual[number] >= 0, f'{id_}: invalid {number}')
        require(visual['meadow_density'] <= 1 and type(visual['spatial_bush']) is bool, f'{id_}: invalid meadow or bush profile')
        require(isinstance(visual['region'], list) and len(visual['region']) == 4 and all(type(n) is int and n >= 0 for n in visual['region']), f'{id_}: invalid sprite rectangle')
        require(type(visual['row_stage']) is int and -1 <= visual['row_stage'] <= 2, f'{id_}: invalid authored row stage')
        kind = visual['kind']
        require((kind == 'roof') == (layer == 'roof'), f'{id_}: roofs require the independent overhead layer')
        require(kind != 'roof' or (visual['source'] == -1 and shadows[visual['shadow']]['parts'] and all(p['kind'] == 'box' for p in shadows[visual['shadow']]['parts']) and 'blocks_movement' not in tile_flags), f'{id_}: invisible roofs require solid shadow geometry and cannot block walking')
        require('provides_shelter' not in tile_flags or layer == 'roof', f'{id_}: shelter requires a roof')
        require(kind != 'mesh' or (layer in {'plant', 'fence', 'wall'} and isinstance(visual.get('mesh'), str) and re.fullmatch(r'[a-z][a-z0-9_]*:[a-z][a-z0-9_]*', visual['mesh'])), f'{id_}: mesh rendering requires a named object preset')
        require(kind == 'mesh' or 'mesh' not in visual, f'{id_}: mesh preset on non-mesh rendering')
        require(kind != 'mesh' or visual['shadow'] == 'none', f'{id_}: mesh parts declare their own shadow geometry')
        require(kind != 'terrain' or (layer == 'terrain' and visual.get('material') in MATERIALS), f'{id_}: terrain requires a supported material')
        require(kind == 'terrain' or layer != 'terrain', f'{id_}: terrain layer requires terrain rendering')
        require(kind != 'atlas' or visual['source'] >= 0, f'{id_}: atlas rendering requires a source')
        require(kind != 'sprite' or (layer == 'plant' and all(n > 0 for n in visual['region'][2:])), f'{id_}: sprite requires a plant rectangle')
        require(kind != 'farm_row' or visual['row_stage'] >= 0, f'{id_}: farm row requires an authored stage')
        require(kind != 'farm_row' or layer in {'floor', 'plant'}, f'{id_}: farm row requires a floor or plant layer')
        require(kind == 'farm_row' or visual['row_stage'] == -1, f'{id_}: row stage on non-row rendering')
        shadow_parts = shadows[visual['shadow']]['parts']
        has_shrub = any(part['kind'] == 'shrub' for part in shadow_parts)
        require(visual['spatial_bush'] == has_shrub and (not has_shrub or kind == 'sprite'), f'{id_}: spatial bush and shrub geometry must be declared together')
        require(not any(part['kind'] == 'sprite' for part in shadow_parts) or kind in {'sprite', 'farm_row', 'atlas'}, f'{id_}: a silhouette requires object artwork')
        require(not any(part['kind'] == 'connected_box' for part in shadow_parts) or kind == 'atlas', f'{id_}: connected geometry requires connected atlas artwork')
        require(visual['meadow_density'] == 0 or (kind == 'terrain' and 'land' in tile_flags), f'{id_}: meadow requires land terrain')
        require(('land' in tile_flags) == (layer == 'terrain' and visual.get('material') != 'water'), f'{id_}: inconsistent land flag')
        require('gentle_shore' not in tile_flags or 'land' in tile_flags, f'{id_}: gentle shore requires land')
        require('sandy_substrate' not in tile_flags or 'land' in tile_flags, f'{id_}: sandy substrate requires land')
        require(visual.get('material') != 'sand' or {'gentle_shore', 'sandy_substrate'} <= set(tile_flags), f'{id_}: sand requires a gentle sandy shore')
        require('spans_water' not in tile_flags or 'walkable' in tile_flags, f'{id_}: a water span must be walkable')
        require(kind != 'bridge' or (layer == 'path' and 'spans_water' in tile_flags), f'{id_}: bridge rendering requires a path that spans water')
        targets = visual.get('connects_to', [])
        require(isinstance(targets, list) and len(targets) == len(set(targets)) and all(g in groups for g in targets), f'{id_}: invalid connection targets')
        require(not targets or 'connection_group' in visual, f'{id_}: connection targets require a group')
        visual['group_mask'] = 1 << groups.index(visual['connection_group']) if 'connection_group' in visual else 0
        visual['target_mask'] = sum(1 << groups.index(g) for g in targets)
        visual['atlas_layer'] = layers.index(visual['atlas_layer'])
        records.append({'value': value, 'id': id_, 'key': key, 'layer': layers.index(layer), 'flags': sum(1 << flags.index(f) for f in tile_flags), 'visual': visual})
        ids.add(id_)
        keys.add(key)
        values.add(value)
    records.sort(key=lambda record: record['value'])
    require([record['value'] for record in records] == list(range(len(records))), 'Tile values must be contiguous from zero')
    rules = [[r['id'], r['layer'], r['flags']] for r in records]
    fingerprint = digest({'layers': layers, 'flags': flags, 'tiles': records, 'shadow_profiles': shadows})
    rules_hash = digest({'layers': layers, 'flags': flags, 'tiles': rules})
    gd = ['# Generated by tools/generate_content.py. Do not edit.', 'class_name BuiltinContent', 'extends RefCounted', '',
          'enum Layer { ' + ', '.join(v.upper() for v in layers) + ' }', f'const LAYER_COUNT = {len(layers)}',
          'enum Tile { ' + ', '.join(f"{r['key']} = {r['value']}" for r in records) + ' }',
          'enum Flag { ' + ', '.join(f'{v.upper()} = {1 << i}' for i, v in enumerate(flags)) + ' }', '',
          f'const FINGERPRINT = "{fingerprint}"', f'const RULES_HASH = "{rules_hash}"',
          'const SHADOW_PROFILES = ' + json.dumps(shadows, separators=(',', ': ')),
          'const IDS = ' + json.dumps({r['id']: r['value'] for r in records}),
          'const LAYERS = ' + json.dumps([r['layer'] for r in records]),
          'const FLAGS = ' + json.dumps([r['flags'] for r in records]), 'const RECORDS = [']
    gd += ['\t' + json.dumps(r, separators=(',', ': ')) + ',' for r in records]
    gd += [']', ''] + regional_finishes()
    cpp = ['// Generated by tools/generate_content.py. Do not edit.', '#pragma once', '#include <array>', '#include <cstdint>', 'namespace ew {',
           'enum class Layer : int { ' + ', '.join(f'{v.upper()}={i}' for i, v in enumerate(layers)) + ' };',
           'enum class Tile : int { ' + ', '.join(f"{r['key']}={r['value']}" for r in records) + ' };',
           'enum class ContentFlag : uint64_t { ' + ', '.join(f'{v.upper()}={1 << i}ULL' for i, v in enumerate(flags)) + ' };',
           f'inline constexpr const char *CONTENT_FINGERPRINT = "{fingerprint}";',
           f'inline constexpr const char *CONTENT_RULES_HASH = "{rules_hash}";',
           'struct ContentRule { int layer; uint64_t flags; };',
           f'inline constexpr std::array<ContentRule, {len(records)}> ContentRules = {{{{']
    cpp += [f"    {{{r['layer']}, {r['flags']}ULL}}," for r in records]
    cpp += ['}};', 'inline constexpr bool valid_tile(int tile) { return tile >= 0 && tile < int(ContentRules.size()); }',
            'inline constexpr bool has_flag(int tile, ContentFlag flag) {',
            '    return valid_tile(tile) && (ContentRules[tile].flags & uint64_t(flag)) != 0;', '}', '}', '']
    rust = ['// Generated by tools/generate_content.py. Do not edit.',
            f'pub const FINGERPRINT: &str = "{fingerprint}";',
            '#[rustfmt::skip]',
            f'pub const RULES: [(i16, u32); {len(records)}] = [']
    rust += [f"    ({r['layer']}, {r['flags']}), // {r['key']}" for r in records]
    rust += ['];'] + [f'pub const {v.upper()}: u32 = {1 << i};' for i, v in enumerate(flags)] + ['']
    return '\n'.join(gd), '\n'.join(cpp), '\n'.join(rust)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check', action='store_true', help='Fail if checked-in generated tables are stale')
    args = parser.parse_args()
    try:
        compiled = compile_content(json.loads(SOURCE.read_text()))
    except (ValueError, KeyError, TypeError) as error:
        raise SystemExit(f'Invalid content: {error}') from error
    for path, content in zip([GODOT, NATIVE, ROOT / "crates/terrain/src/content.rs"], compiled):
        if not path.exists() or path.read_text() != content:
            if args.check:
                raise SystemExit(f'Generated content differs: {path}; run python3 tools/generate_content.py')
            path.write_text(content)


if __name__ == '__main__':
    main()
