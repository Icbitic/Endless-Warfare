"""Keep macOS visual validation off the desktop, with real Metal rendering."""
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile


# Only the temporary test project uses these settings and the AppKit extension.
SETTINGS = """[threading]
worker_pool/max_threads=2
[display]
window/size/mode=1
window/size/no_focus=true
window/size/initial_position_type=0
window/size/initial_position=Vector2i(-24000,-24000)
[application]
run/flush_stdout_on_print=true
"""
EXTENSION = """[configuration]
entry_symbol="ew_test_window"
compatibility_minimum="4.7"
[libraries]
macos.arm64="res://libquiet.dylib"
"""


def prepare(root: Path, project: Path) -> None:
    project.mkdir()
    for item in root.iterdir():
        if item.name.startswith('.') or item.name in {'project.godot', 'override.cfg', 'builds'}:
            continue
        (project / item.name).symlink_to(item)
    fixtures = root / 'builds/cargo/release/examples/fixture'
    if fixtures.exists():
        target = project / fixtures.relative_to(root)
        target.parent.mkdir(parents=True, exist_ok=True)
        target.symlink_to(fixtures)
    shutil.copyfile(root / 'project.godot', project / 'project.godot')
    (project / 'override.cfg').write_text(SETTINGS)
    cache = project / '.godot'
    cache.mkdir()
    imported = root / '.godot'
    for name in ('global_script_class_cache.cfg', 'uid_cache.bin', 'scene_groups_cache.cfg'):
        if (imported / name).exists():
            shutil.copyfile(imported / name, cache / name)
    for name in ('imported', 'shader_cache'):
        (cache / name).symlink_to(imported / name)

    # Use the same GDExtension headers as the project's native build.
    headers = root / 'builds/native/deps/godot-cpp/gdextension'
    subprocess.run(['nice', '-n', '8', 'xcrun', 'clang', '-dynamiclib', '-fobjc-arc',
                    '-I', str(headers), '-framework', 'AppKit', '-o', str(project / 'libquiet.dylib'),
                    str(Path(__file__).with_suffix('.m'))], check=True)
    (project / 'quiet.gdextension').write_text(EXTENSION)
    (cache / 'extension_list.cfg').write_text(
        'res://quiet.gdextension\n' + (imported / 'extension_list.cfg').read_text())


def quiet_run(output: str) -> bool:
    """Launch Services reports launching, so also require a complete silent lifecycle."""
    checks = [line for line in output.splitlines() if line.startswith('EW_CHECK ')]
    return (len(checks) >= 2 and all(
        line == 'EW_CHECK current=0 active=0 activations=0 keys=0 exposures=0' for line in checks)
        and 'EW_TEST_WINDOW alpha=0 before_order=1, initial_visible=0' in output
        and 'EW_HIDDEN visible=0 focus=0 alpha=0.0' in output
        and 'EW_DONE visible=0 focus=0 alpha=0.0' in output)


def reported_success(output: str) -> bool:
    # open -W waits for termination but does not propagate SceneTree.quit(1).
    return bool(re.search(r'\bPASS\b|^TEMPORAL_LIGHT_RESULT .*"failures":0\b', output, re.M)
                and not re.search(r'\bFAIL(?:ED|URE)?\b', output))


def is_bundle(binary: str) -> bool:
    return sys.platform == 'darwin' and Path(binary).resolve().parent.parent.parent.suffix == '.app'


def launch(command: list[str], home: Path, stdout: Path, stderr: Path, timeout: int = 0) -> list[str]:
    app = Path(command[0]).resolve().parent.parent.parent
    if app.suffix != '.app' or '--script' not in command or '--headless' in command:
        raise ValueError('A graphical script and a macOS app bundle are required')
    args = command[1:]
    args[args.index('--path') + 1] = str(home / 'render')
    if '--minimized' in args[:args.index('--script')]:
        args.remove('--minimized')
    stdout.write_bytes(b'')
    stderr.write_bytes(b'')
    return ['/usr/bin/open', '-n', '-j', '-g', '-W', '--stdout', str(stdout), '--stderr', str(stderr),
            '--env', f'HOME={home}', '--env', f'EW_TEST_TIMEOUT={timeout}', '-a', str(app), '--args',
            '--position', '-24000,-24000', '--audio-driver', 'Dummy', *args]


def run(root: Path, command: list[str], timeout: int) -> subprocess.CompletedProcess:
    with tempfile.TemporaryDirectory(prefix='EW-test-') as folder:
        home = Path(folder)
        prepare(root, home / 'render')
        stdout, stderr = home / 'output.log', home / 'errors.log'
        argv = launch(command, home, stdout, stderr, timeout)
        try:
            process = subprocess.run(argv, stdin=subprocess.DEVNULL, timeout=timeout)
        except subprocess.TimeoutExpired as error:
            error.stdout = stdout.read_bytes() + stderr.read_bytes()
            raise
        output = stdout.read_text(errors='replace') + stderr.read_text(errors='replace')
        status = process.returncode
        if not quiet_run(output):
            output += '\nERROR: Hidden test window lifecycle was incomplete or took focus.\n'
            status = 1
        elif not reported_success(output):
            output += '\nERROR: No successful test result from Godot.\n'
            status = 1
        return subprocess.CompletedProcess(command, status, stdout=output)


if __name__ == '__main__':
    import argparse
    from cluster import ROOT, godot

    parser = argparse.ArgumentParser(description='Run a forced-draw benchmark with an invisible Metal surface.')
    parser.add_argument('test', choices=['weather', 'zoom', 'histories'])
    parser.add_argument('output', type=Path)
    parser.add_argument('options', nargs='*', help='Additional benchmark arguments')
    request = parser.parse_args()
    if not is_bundle(godot()):
        parser.error('Set GODOT_BIN to the executable in Godot.app on macOS')
    if request.test == 'zoom' and request.options:
        parser.error('The background zoom benchmark always uses forced drawing')
    options = ['forced'] if request.test == 'zoom' else request.options
    command = [godot(), '--path', str(ROOT), '--minimized', '--resolution', '960x600', '--script',
               f'res://tools/benchmarks/benchmark_{request.test}.gd', '--', str(request.output.resolve()), *options]
    result = run(ROOT, command, 1200)
    print(result.stdout, end='')
    sys.exit(result.returncode or int(bool(re.search(r'^ERROR:|SCRIPT ERROR:', result.stdout, re.M))))
