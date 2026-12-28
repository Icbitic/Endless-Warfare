#!/usr/bin/env python3
"""Check production boundaries, resource references and test registration."""
import ast
import json
from pathlib import Path
import re
import sys
from urllib.parse import unquote

ROOT = Path(__file__).resolve().parents[1]
SOURCE_ROOTS = ('core', 'game_world', 'server', 'ui')
SOURCE_SUFFIXES = {'.gd', '.gdshader', '.gdshaderinc', '.tscn', '.tres'}
RESOURCE_SUFFIXES = SOURCE_SUFFIXES | {'.png', '.json', '.bin', '.res', '.ttf', '.otf', '.svg', '.cfg'}
RESOURCE = re.compile(r'["\'](res://[^"\'\n]+)["\']')
RETIRED_SYMBOLS = ('OUTPUT_IS_SRGB', 'gl_compatibility', 'trial_', 'PixelObjectBuilder', 'CanopyContact')
REQUIRED_HEADLESS = {'check_resources', 'tree_asset_test',
                     'overview_raster_test', 'overview_worker_test', 'weather_state_test',
                     'island_details_test', 'island_ground_test', 'woodland_details_test',
                     'baked_catalog_test', 'map_summary_test', 'presentation_state_test'}
REQUIRED_VISUAL = {'tree_paint_render_test', 'lightloom_game_test', 'landscape_overview_test', 'weather_render_test',
                   'lightloom_receiver_cache_test', 'zoom_shadow_stability_test', 'map_summary_render_test'}


def check_source(root: Path, paths: list[Path]) -> list[str]:
    errors = []
    for path in paths:
        text = path.read_text()
        label = str(path.relative_to(root))
        for symbol in RETIRED_SYMBOLS:
            if symbol in text:
                errors.append(f'{label}: retired renderer symbol {symbol}')
        if path.name in {'world_renderer.gd', 'world_weather.gd'}:
            for prefix in ('_foliage_pass._', '_overview._', '_renderer._'):
                if prefix in text: errors.append(f'{label}: presentation crosses a private boundary: {prefix}')
        if path.name == 'mesh_object_library.gd' and 'from_sprite(' in text:
            errors.append(f'{label}: runtime must load the prepared mesh resource')
        for reference in RESOURCE.findall(text):
            relative = reference.removeprefix('res://')
            if relative.startswith(('builds/', 'art/', 'tests/', 'tools/')):
                errors.append(f'{label}: production depends on development resource {reference}')
            elif Path(relative).suffix in RESOURCE_SUFFIXES and not (root / relative).is_file():
                errors.append(f'{label}: missing resource {reference}')
    return errors


def check_suites(root: Path, suites: dict) -> list[str]:
    errors = []
    headless = suites['headless']
    visual = [item['name'] for item in suites['visual']]
    for label, names in [('headless', headless), ('visual', visual)]:
        if len(names) != len(set(names)):
            errors.append(f'duplicate {label} test registration')
        for name in names:
            if not (root / 'tests' / (name + '.gd')).is_file():
                errors.append(f'missing {label} test {name}')
    smoke = suites.get('visual_smoke', [])
    if not smoke or not set(smoke) <= set(visual):
        errors.append('visual smoke suite must select registered graphical tests')
    for name in REQUIRED_HEADLESS - set(headless):
        errors.append(f'required headless test is unregistered: {name}')
    for name in REQUIRED_VISUAL - set(visual):
        errors.append(f'required visual test is unregistered: {name}')
    registered = set(headless) | set(visual) | set(suites['external'])
    for path in (root / 'tests').glob('*.gd'):
        if path.stem not in registered:
            errors.append(f'unregistered test: {path.name}')
    return errors


def check_documentation(root: Path) -> list[str]:
    errors = []
    paths = list((root / 'docs').glob('*.md')) + [root / path for path in
        ('README.md', 'CONTRIBUTING.md', 'tools/README.md', 'tests/README.md', 'tools/assets/README.md')]
    for path in paths:
        for reference in re.findall(r'\]\(([^)\s]+)\)', path.read_text()):
            target = unquote(reference.split('#', 1)[0])
            if not target or ':' in target:
                continue
            if not (path.parent / target).exists():
                errors.append(f'{path.relative_to(root)}: broken documentation link {reference}')
    return errors


def check_repository(root: Path = ROOT) -> list[str]:
    errors = []
    sources = [path for folder in SOURCE_ROOTS for path in (root / folder).rglob('*')
               if path.suffix in SOURCE_SUFFIXES]
    sources.extend(root.glob('*.gd'))
    sources.extend(root.glob('*.tscn'))
    errors.extend(check_source(root, sources))
    for path in (root / 'tools').rglob('*.py'):
        try:
            ast.parse(path.read_text(), filename=str(path))
        except SyntaxError as error:
            errors.append(f'{path.relative_to(root)}: {error}')
    suites = json.loads((root / 'tests/suites.json').read_text())
    errors.extend(check_suites(root, suites))
    errors.extend(check_documentation(root))
    settings = (root / 'project.godot').read_text()
    if 'renderer/rendering_method="forward_plus"' not in settings or 'gl_compatibility' in settings:
        errors.append('project must use Forward+ without renderer compatibility overrides')
    catalog = json.loads((root / 'asset/vegetation/mesh-objects.json').read_text())
    if catalog.get('schema_version') != 3 or {'pixel_objects', 'presets'} & catalog.keys():
        errors.append('mesh catalog must use the current schema without retired tree definitions')
    workflow = (root / '.github/workflows/native.yml').read_text()
    if '--visual-smoke' not in workflow or 'path: builds/validation/*.log' in workflow:
        errors.append('CI must run graphical smoke and keep nested validation artifacts')
    exports = (root / 'export_presets.cfg').read_text()
    if exports.count('exclude_filter=') != exports.count('exclude_filter="builds/*,'):
        errors.append('every export preset must exclude generated builds')
    return errors


def main() -> int:
    errors = check_repository()
    for error in errors:
        print('ERROR:', error)
    print(f'REPOSITORY_CHECK: {"FAIL" if errors else "PASS"}; {len(errors)} issue(s)')
    return int(bool(errors))


if __name__ == '__main__':
    sys.exit(main())
