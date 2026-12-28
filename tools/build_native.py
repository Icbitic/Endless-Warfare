#!/usr/bin/env python3
"""Build the pinned C++ runtime against the installed Godot API."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
from cluster import ROOT, godot, pg_binary

GODOT_CPP = '27d9dd23c83871e0619fca5dc2cddfbfd69e926a'


def run(*args, **kwargs):
    subprocess.run([str(x) for x in args], check=True, **kwargs)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--jobs', type=int, default=min(4, os.cpu_count() or 2))
    parser.add_argument('--skip-import', action='store_true', help='An open editor will rescan resources itself')
    args = parser.parse_args()
    work = ROOT / 'builds/native'
    source = work / 'deps/godot-cpp'
    source.parent.mkdir(parents=True, exist_ok=True)
    if not (source / '.git').exists():
        run('git', 'clone', '--branch', '4.5', 'https://github.com/godotengine/godot-cpp.git', source)
    head = subprocess.check_output(['git', '-C', str(source), 'rev-parse', 'HEAD'], text=True).strip()
    if head != GODOT_CPP:
        run('git', '-C', source, 'fetch', '--depth=1', 'origin', GODOT_CPP)
        run('git', '-C', source, 'checkout', '--detach', GODOT_CPP)
    # Godot rewrites its dump unconditionally. Preserve the timestamp when the
    # installed API is unchanged, otherwise Ninja rebuilds every binding.
    with tempfile.TemporaryDirectory(prefix='api-', dir=work) as directory:
        run(godot(), '--headless', '--dump-extension-api', cwd=directory)
        dumped = Path(directory) / 'extension_api.json'
        api = work / 'extension_api.json'
        if not api.exists() or api.read_bytes() != dumped.read_bytes():
            shutil.copyfile(dumped, api)
    config = pg_binary('pg_config')
    inc = subprocess.check_output([config, '--includedir'], text=True).strip()
    lib = Path(subprocess.check_output([config, '--libdir'], text=True).strip())
    library = next((p for name in ['libpq.dylib', 'libpq.so', 'libpq.lib'] if (p := lib / name).exists()), None)
    if not library:
        raise RuntimeError(f'libpq not found in {lib}')
    extra = []
    if Path('/opt/homebrew/opt/nlohmann-json').exists():
        extra.append('-DCMAKE_PREFIX_PATH=/opt/homebrew/opt/nlohmann-json')
    run('cmake', '-S', ROOT / 'native', '-B', work / 'cmake', '-G', 'Ninja', '-DCMAKE_BUILD_TYPE=Release', f'-DPostgreSQL_LIBRARY={library}', f'-DPostgreSQL_INCLUDE_DIR={inc}', *extra)
    run('cmake', '--build', work / 'cmake', '-j', args.jobs)
    run('ctest', '--test-dir', work / 'cmake', '--output-on-failure')
    if not args.skip_import:
        run(godot(), '--headless', '--editor', '--path', ROOT, '--import', '--quit')


if __name__ == '__main__':
    main()
