#!/usr/bin/env python3
"""Build a self-contained Apple Silicon local-play app from a prepared checkout."""
import argparse
from importlib.metadata import distribution
from pathlib import Path
import os
import shutil
import subprocess
import sys
import sysconfig
import tempfile

from bundle_macos import dependencies, external
from cluster import ROOT, godot, pg_binary
from export_art import export_lock

OUT = ROOT / 'builds/standalone-macos'
APP = OUT / 'Endless Warfare.app'


def run(*args):
    subprocess.run(list(map(str, args)), check=True, cwd=ROOT)


def release_framework():
    # The editor's template_debug bindings are incompatible with the release
    # executable. Build in a separate directory, leaving a running editor alone.
    api = OUT / 'api'
    api.mkdir(exist_ok=True)
    previous = api / 'extension_api.json'
    with tempfile.TemporaryDirectory(dir=api) as tmp:
        (Path(tmp) / "project.godot").write_text("[threading]\nworker_pool/max_threads=2\n")
        subprocess.run(['/usr/bin/nice', '-n', '5', godot(), '--headless', '--dump-extension-api'],
                       cwd=tmp, check=True)
        new = Path(tmp) / previous.name
        if not previous.exists() or previous.read_bytes() != new.read_bytes():
            new.replace(previous)
    config = pg_binary('pg_config')
    lib = Path(subprocess.check_output([config, '--libdir'], text=True).strip())
    inc = subprocess.check_output([config, '--includedir'], text=True).strip()
    run('cmake', '-S', ROOT / 'native', '-B', OUT / 'release', '-G', 'Ninja',
        '-DCMAKE_BUILD_TYPE=Release', '-DGODOTCPP_TARGET=template_release',
        f'-DEW_BIN_DIR={OUT / "bin"}', f'-DEW_API_SOURCE={previous}',
        f'-DPostgreSQL_LIBRARY={lib / "libpq.dylib"}', f'-DPostgreSQL_INCLUDE_DIR={inc}',
        '-DCMAKE_PREFIX_PATH=/opt/homebrew/opt/nlohmann-json')
    run('cmake', '--build', OUT / 'release', '--target', 'endless_world', '-j2')
    return OUT / 'bin/endless_world.framework'


def database(destination: Path):
    """Preserve the relative bin/share/lib paths compiled into Homebrew PG."""
    config = pg_binary('pg_config')
    def pg_path(option):
        return Path(subprocess.check_output([config, option], text=True).strip())
    binaries = pg_path('--bindir')
    shared = pg_path('--sharedir')
    modules = pg_path('--pkglibdir')
    prefix = Path(os.path.commonpath([binaries, shared, modules]))
    bindir = destination / binaries.relative_to(prefix)
    libdir = destination / modules.relative_to(prefix)
    bindir.mkdir(parents=True)
    libdir.mkdir(parents=True, exist_ok=True)
    if bindir != destination / 'bin':
        (destination / 'bin').symlink_to(bindir.relative_to(destination))
    shutil.copytree(shared, destination / shared.relative_to(prefix))
    files = {(binaries / name).resolve(): bindir / name for name in ('initdb','pg_ctl','postgres','psql')}
    for pattern in ('plpgsql', 'dict_snowball', '*_and_*', '*_sjis*', 'latin*', 'cyrillic*'):
        for module in modules.glob(pattern + '.dylib'):
            files[module.resolve()] = libdir / module.name
    todo = list(files)
    notices = destination / 'Licenses'
    notices.mkdir()
    while todo:
        source = todo.pop()
        target = files[source]
        target.parent.mkdir(exist_ok=True)
        shutil.copyfile(source, target)
        target.chmod(0o755)
        edits = []
        for name in dependencies(source):
            child = external(source, name)
            if not child:
                continue
            if child not in files:
                location = destination / 'Libraries' / child.name
                if location in files.values():
                    raise RuntimeError(f'Conflicting libraries named {child.name}')
                files[child] = location
                todo.append(child)
            edits += ['-change', name, '@loader_path/' + os.path.relpath(files[child], target.parent)]
        if edits:
            run('install_name_tool', *edits, target)
        run('codesign', '--force', '--sign', '-', target)
        for parent in source.parents:
            if parent.parent.parent.name == 'Cellar':
                for pattern in ('COPYRIGHT*','LICENSE*','COPYING*','NOTICE*'):
                    for license_file in parent.glob(pattern):
                        if license_file.is_file():
                            shutil.copyfile(license_file, notices / (parent.parent.name + '-' + license_file.name))
                break


def export(stage: Path, app: Path):
    # Keep the editor's open checkout and worker settings untouched.
    for folder in ('asset','bin','content','core','fonts','game_world','native','protocol','server','tilesets','ui'):
        skip = ['.DS_Store', '*.pyc']
        if folder == 'asset':
            # The runtime resource embeds foliage, contact maps and outdoor props.
            skip.extend(['lightloom', 'biome-details',
                         'woodland-details', 'island-details', 'settlements'])
        shutil.copytree(ROOT / folder, stage / folder, ignore=shutil.ignore_patterns(*skip))
    for pattern in ('*.gd','*.gd.uid','*.tscn','*.png','*.png.import','settings.json'):
        for path in ROOT.glob(pattern):
            shutil.copy2(path, stage)
    project = (ROOT / 'project.godot').read_text()
    # The local supervisor waits for the gateway and host readiness messages.
    project = project.replace('[application]', '[application]\nrun/flush_stdout_on_print=true', 1)
    project = project.replace('config/custom_user_dir_name=".endlesswarfare"', 'config/custom_user_dir_name="Endless Warfare"')
    project = project.replace('enabled=PackedStringArray("res://addons/local_cluster/plugin.cfg")', 'enabled=PackedStringArray()')
    project += '\n[threading]\nworker_pool/max_threads=2\n'
    (stage / 'project.godot').write_text(project)
    presets = (ROOT / 'export_presets.cfg').read_text().replace('[preset.0]', '[preset.0]\ncustom_features="local_play"', 1)
    (stage / 'export_presets.cfg').write_text(presets)
    # Reuse the imported textures when present. The export scan updates changed files.
    cache = ROOT / '.godot/imported'
    if cache.is_dir():
        shutil.copytree(cache, stage / '.godot/imported')
    run('/usr/bin/nice', '-n', '5', godot(), '--headless', '--path', stage, '--export-release', 'macOS', app)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--published-art', action='store_true',
                        help='Package the verified game art while leaving saved Aseprite drafts pending')
    args = parser.parse_args()
    OUT.mkdir(parents=True, exist_ok=True)
    framework = release_framework()
    with tempfile.TemporaryDirectory(dir=OUT) as tmp:
        temp = Path(tmp)
        app = temp / APP.name
        stage = temp / 'project'
        stage.mkdir()
        with export_lock(read_only=True):
            run(sys.executable, 'tools/export_art.py', '--check-published' if args.published_art else '--check')
            export(stage, app)
        exported = app / 'Contents/Frameworks' / framework.name
        shutil.rmtree(exported)
        shutil.copytree(framework, exported)
        local = app / 'Contents/Resources/Local'
        run(sys.executable, '-m', 'PyInstaller', '--noconfirm', '--onedir', '--log-level', 'WARN',
            '--name', 'Service', '--distpath', local, '--workpath', OUT / 'work',
            '--specpath', OUT, ROOT / 'tools/standalone_host.py')
        (local / 'Service/protocol').mkdir()
        shutil.copyfile(ROOT / 'protocol/contracts.json', local / 'Service/protocol/contracts.json')
        database(local / 'Database')
        shutil.copy2(ROOT / 'LICENSE', local)
        shutil.copy2(ROOT / 'fonts/License.txt', local / 'Kenney-Pixel-License.txt')
        shutil.copy2(Path(sysconfig.get_path('stdlib')) / 'LICENSE.txt', local / 'Python-LICENSE.txt')
        for item in distribution('pyinstaller').files:
            if item.name == 'COPYING.txt' and 'licenses' in item.parts:
                shutil.copy2(item.locate(), local / 'PyInstaller-COPYING.txt')
        for name in ('LICENSE.txt','COPYRIGHT.txt'):
            source = Path(godot()).resolve().parents[3] / name
            if source.exists():
                shutil.copy2(source, local / ('Godot-' + name))
        run('codesign', '--force', '--sign', '-', app)
        run('codesign', '--verify', '--deep', '--strict', app)
        if APP.exists():
            APP.rename(temp / 'previous.app')
        app.rename(APP)
        print(APP)


if __name__ == '__main__':
    main()
