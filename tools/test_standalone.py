"""Check the Mac app with a disposable home directory and no developer tools on PATH."""
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import tempfile
import time


def play(binary: Path, home: Path, profile: Path) -> str:
    environment = dict(os.environ, HOME=str(home), PATH='/usr/bin:/bin:/usr/sbin:/sbin')
    # Exercise a Finder launch, where no terminal locale is inherited.
    for key in list(environment):
        if key in ('LANG', 'LANGUAGE') or key.startswith('LC_'):
            del environment[key]
    # A fresh standalone world should use the signed, server-built atlas.
    charts = profile / 'charts'
    frames = '1800'
    result = subprocess.run(['/usr/bin/nice', '-n', '5', binary, '--headless',
                             '--resolution', '960x600', '--quit-after', frames],
                            env=environment, cwd=home, timeout=150, text=True,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    log = result.stdout
    ready = re.search(r'Local island ready at (\[[^\n]+\]) after (\d+) ms', log)
    if result.returncode or 'ERROR:' in log or not ready:
        raise RuntimeError(f'Game failed to open an island (exit {result.returncode})\n{log[-1500:]}')
    save = profile / 'World-5'
    if not (save / 'map.json').is_file():
        raise RuntimeError('No local save in the isolated home')
    pages = re.search(r'Local chart pages from package (\d+)', log)
    if not pages or int(pages[1]) < 1 + 48 * 12 or any(charts.glob('map_256_*.chart')):
        raise RuntimeError(f'Local play did not reuse the complete packaged globe\n{log[-1500:]}')
    print(f'Island ready in {ready[2]} ms, {pages[1]} chart pages loaded from the package.')
    deadline = time.monotonic() + 15
    while (save / 'running.json').exists() or (save / 'postgres/postmaster.pid').exists():
        if time.monotonic() > deadline:
            raise TimeoutError('Local servers did not shut down with the game')
        time.sleep(.2)
    return ready.group(1)


def main():
    app = (Path(sys.argv[1]) if len(sys.argv) > 1 else
           Path('builds/standalone-macos/Ebbwoven.app')).resolve()
    subprocess.run(['codesign', '--verify', '--deep', '--strict', app], check=True)
    metadata = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
    for key in ('CFBundleName', 'CFBundleDisplayName', 'CFBundleExecutable'):
        if metadata.get(key) != 'Ebbwoven':
            raise AssertionError(f'Incorrect {key} in the packaged app')
    if metadata.get('CFBundleIdentifier') != 'org.icbitic.ebbwoven':
        raise AssertionError('Incorrect Ebbwoven bundle identifier')
    with tempfile.TemporaryDirectory(prefix='Ebbwoven test ') as directory:
        home = Path(directory)
        support = home / 'Library/Application Support'
        support.mkdir(parents=True)
        binary = app / 'Contents/MacOS/Ebbwoven'
        profile = support / 'Ebbwoven'
        first = play(binary, home, profile)
        identity = (profile / 'player.identity').read_bytes()
        second = play(binary, home, profile)
        if (profile / 'player.identity').read_bytes() != identity:
            raise AssertionError('The player identity changed between launches')
        if first != second:
            raise AssertionError('A new launch did not return to the same island')
        print(f'PASS. Created and resumed the island at {first}. Local servers stopped on both exits.')


if __name__ == '__main__':
    main()
