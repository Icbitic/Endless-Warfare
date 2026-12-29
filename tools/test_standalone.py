"""Check the Mac app with a disposable home directory and no developer tools on PATH."""
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time


def play(binary: Path, home: Path) -> str:
    environment = dict(os.environ, HOME=str(home), PATH='/usr/bin:/bin:/usr/sbin:/sbin')
    # Exercise a Finder launch, where no terminal locale is inherited.
    for key in list(environment):
        if key in ('LANG', 'LANGUAGE') or key.startswith('LC_'):
            del environment[key]
    # The first visit also surveys the globe. Allow 90 seconds at 60 fps
    # for a cold chart and 30 for a return visit to the same world.
    charts = home / 'Library/Application Support/Endless Warfare/charts'
    frames = '1800' if any(charts.glob('*.chart')) else '5400'
    result = subprocess.run(['/usr/bin/nice', '-n', '5', binary, '--headless',
                             '--resolution', '960x600', '--quit-after', frames],
                            env=environment, cwd=home, timeout=150, text=True,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    log = result.stdout
    ready = re.search(r'Local island ready at (\[[^\n]+\])', log)
    if result.returncode or 'ERROR:' in log or not ready:
        raise RuntimeError(f'Game failed to open an island (exit {result.returncode})\n{log[-1500:]}')
    save = home / 'Library/Application Support/Endless Warfare/World-5'
    if not (save / 'map.json').is_file():
        raise RuntimeError('No local save in the isolated home')
    if not any(charts.glob('*.chart')):
        raise RuntimeError('Local play opened without the nautical chart')
    deadline = time.monotonic() + 15
    while (save / 'running.json').exists() or (save / 'postgres/postmaster.pid').exists():
        if time.monotonic() > deadline:
            raise TimeoutError('Local servers did not shut down with the game')
        time.sleep(.2)
    return ready.group(1)


def main():
    app = (Path(sys.argv[1]) if len(sys.argv) > 1 else
           Path('builds/standalone-macos/Endless Warfare.app')).resolve()
    subprocess.run(['codesign', '--verify', '--deep', '--strict', app], check=True)
    with tempfile.TemporaryDirectory(prefix='Endless Warfare test ') as directory:
        home = Path(directory)
        (home / 'Library/Application Support').mkdir(parents=True)
        binary = app / 'Contents/MacOS/Endless Warfare'
        first = play(binary, home)
        second = play(binary, home)
        if first != second:
            raise AssertionError('A new launch did not return to the same island')
        print(f'PASS. Created and resumed the island at {first}. Local servers stopped on both exits.')


if __name__ == '__main__':
    main()
