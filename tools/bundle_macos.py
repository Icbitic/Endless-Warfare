#!/usr/bin/env python3
"""Build a relocatable, ad-hoc signed native framework for one Godot extension."""
import plistlib
import shutil
import subprocess
import sys
from pathlib import Path


def run(*args):
    subprocess.run([str(a) for a in args], check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)


def dependencies(path):
    lines = subprocess.check_output(['otool', '-L', str(path)], text=True).splitlines()[1:]
    return [line.strip().split(' (', 1)[0] for line in lines]


def install_id(path):
    lines = subprocess.check_output(['otool', '-D', str(path)], text=True).splitlines()
    return lines[1] if len(lines) > 1 else None


def external(path, value):
    if value.startswith(('/usr/lib/', '/System/')):
        return None
    if value.startswith('@loader_path/'):
        candidate = path.parent / value[len('@loader_path/'):]
    elif value.startswith('/'):
        candidate = Path(value)
    elif value.startswith('@rpath/') and value.endswith(path.name):
        return None  # This library's own install ID.
    else:
        raise RuntimeError(f'Unresolved native dependency {value} in {path}')
    candidate = candidate.resolve(strict=True)
    return None if candidate.samefile(path) else candidate


def bundle(binary, destination):
    binary = binary.resolve(strict=True)
    graph = {}
    pending = [binary]
    while pending:
        path = pending.pop()
        if path in graph:
            continue
        edges = {}
        own_id = install_id(path)
        for value in dependencies(path):
            if value == own_id:
                continue
            resolved = external(path, value)
            if resolved:
                edges[value] = resolved
                pending.append(resolved)
        graph[path] = edges
    names = {}
    for path in graph:
        if path != binary and names.setdefault(path.name, path) != path:
            raise RuntimeError(f'Native dependency name collision: {path.name}')
    # This is exclusively generated output under the ignored bin directory.
    if destination.exists():
        shutil.rmtree(destination)
    libraries = destination / 'Libraries'
    resources = destination / 'Resources'
    notices = resources / 'ThirdPartyLicenses'
    libraries.mkdir(parents=True)
    notices.mkdir(parents=True)
    targets = {path: destination / destination.stem if path == binary else libraries / path.name for path in graph}
    for path, target in targets.items():
        shutil.copy2(path, target)
        target.chmod(0o755)
        edits = ['install_name_tool', '-id', '@rpath/' + target.name]
        for original, dependency in graph[path].items():
            relative = ('Libraries/' if path == binary else '') + dependency.name
            edits += ['-change', original, '@loader_path/' + relative]
        run(*edits, target)
        for parent in path.parents:
            if parent.parent.parent.name == 'Cellar':
                package = parent.parent.name
                for pattern in ['LICENSE*', 'COPYING*', 'COPYRIGHT*', 'NOTICE*']:
                    for license_file in parent.glob(pattern):
                        if license_file.is_file():
                            shutil.copy2(license_file, notices / (package + '-' + license_file.name))
                break
    godot_license = Path(__file__).resolve().parents[1] / 'builds/native/deps/godot-cpp/LICENSE.md'
    if godot_license.exists():
        shutil.copy2(godot_license, notices / 'godot-cpp-LICENSE.md')
    (resources / 'Info.plist').write_bytes(plistlib.dumps({
        'CFBundleExecutable': destination.stem, 'CFBundleIdentifier': 'org.icbitic.' + destination.stem.replace('_', '-'),
        'CFBundlePackageType': 'FMWK', 'CFBundleName': destination.stem,
        'CFBundleInfoDictionaryVersion': '6.0', 'CFBundleSupportedPlatforms': ['MacOSX'],
        'CFBundleVersion': '0.4.0', 'CFBundleShortVersionString': '0.4.0',
    }))
    for target in targets.values():
        run('codesign', '--force', '--sign', '-', target)
    run('codesign', '--force', '--sign', '-', destination)
    print(f'Bundled native framework with {len(graph) - 1} dependency libraries', flush=True)


if __name__ == '__main__':
    bundle(Path(sys.argv[1]), Path(sys.argv[2]))
